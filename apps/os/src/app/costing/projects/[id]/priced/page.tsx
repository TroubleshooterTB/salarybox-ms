'use client';

// The priced item list of a costing project, for the GM / MD and for Sales to build the quotation from.
// Costs and margins are shown only when "Show costs" is ticked (for internal review); the default copy has prices only.
import { useParams } from 'next/navigation';
import { useEffect, useState } from 'react';
import { Button } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { pct, rupees } from '@/lib/costing';
import { type ProjectView, GROUP_LABEL, dimsText } from '@/lib/costingProjects';

export default function PricedList() {
  const { id } = useParams<{ id: string }>();
  const [p, setP] = useState<ProjectView | null>(null);
  const [error, setError] = useState('');
  const [costs, setCosts] = useState(false);
  useEffect(() => { supabase.rpc('os_cproj_view', { p_project: id }).then(({ data, error: e }) => (e ? setError(e.message) : setP(data as ProjectView))); }, [id]);
  if (error) return <p className="text-sm">{error}</p>;
  if (!p) return <p className="text-sm text-ms-muted">Loading…</p>;
  const items = p.items.filter((i) => i.supply !== 'exclude');
  const left = p.items.filter((i) => i.supply === 'exclude');
  const final = p.status === 'approved' || p.status === 'sent';
  const tot = p.totals;
  return (
    <div className="pprint">
      <style>{`
        @page { size: A4 landscape; margin: 10mm; }
        @media print { .no-print { display: none !important; } body { background: white; } }
        .pprint { color: #111; font-size: 10.5px; }
        .sheet { max-width: 277mm; margin: 0 auto; background: white; }
        @media screen { .sheet { padding: 10mm; box-shadow: 0 1px 6px rgba(0,0,0,.12); } }
        .pprint table { width: 100%; border-collapse: collapse; } .pprint th, .pprint td { border-bottom: 1px solid #ddd; padding: 3px 4px; vertical-align: top; }
        .pprint th { text-align: left; font-size: 9px; text-transform: uppercase; letter-spacing: .05em; color: #555; } .r { text-align: right; white-space: nowrap; }
        .pprint tr { break-inside: avoid; }
      `}</style>
      <div className="no-print mb-4 flex flex-wrap items-center justify-between gap-3">
        <label className="flex items-center gap-2 text-sm"><input type="checkbox" checked={costs} onChange={(e) => setCosts(e.target.checked)} />Show costs and margins (internal only)</label>
        <Button variant="accent" onClick={() => window.print()}>Print / Save PDF</Button>
      </div>
      <div className="sheet">
        <div className="mb-3 flex items-start justify-between border-b-2 border-black pb-2">
          <div>
            <div className="text-[10px] font-bold uppercase tracking-[0.2em] text-neutral-500">Minimal Stroke Studio Pvt. Ltd. · Costing</div>
            <h1 className="text-lg font-bold">{p.name}</h1>
            <div>{[p.number, p.client, p.revision].filter(Boolean).join(' · ')}</div>
          </div>
          <div className="text-right">
            <div className={`text-sm font-bold ${final ? '' : 'text-red-700'}`}>{final ? 'Approved prices' : 'DRAFT — not approved yet'}</div>
            <div>{new Date().toLocaleDateString('en-IN', { day: '2-digit', month: 'short', year: 'numeric' })}</div>
            <div>MRP includes GST · project discount {p.expected_discount_pct}% expected</div>
          </div>
        </div>
        <table>
          <thead><tr><th>Code</th><th>Item</th><th>Size</th><th>Materials / finish</th><th className="r">Qty</th>
            {costs && <th className="r">Unit cost</th>}<th className="r">MRP / pc</th><th className="r">MRP total</th>
            <th className="r">At −{p.expected_discount_pct}% (ex GST)</th>{costs && <th className="r">Margin</th>}</tr></thead>
          <tbody>
            {items.map((i) => (
              <tr key={i.id}>
                <td className="font-bold">{i.item_code}</td>
                <td>{i.name}<div className="text-neutral-500">{[GROUP_LABEL[i.grp], i.supply === 'buy_in' ? 'bought in' : null, i.location].filter(Boolean).join(' · ')}</div></td>
                <td>{dimsText(i.dims) || i.dims_text}</td>
                <td>{[i.materials, i.finish].filter(Boolean).join('; ')}</td>
                <td className="r">{Number(i.qty)} {i.unit || ''}</td>
                {costs && <td className="r">{rupees(i.figures.unit_cost)}</td>}
                <td className="r">{rupees(i.figures.unit_mrp)}</td>
                <td className="r font-semibold">{rupees((i.figures.unit_mrp || 0) * Number(i.qty))}</td>
                <td className="r">{rupees((i.figures.unit_net || 0) * Number(i.qty))}</td>
                {costs && <td className="r">{pct(i.figures.margin_pct)}</td>}
              </tr>
            ))}
          </tbody>
          <tfoot><tr className="font-bold"><td colSpan={4}>Total · {tot.items} items · {tot.pieces} pieces</td><td />
            {costs && <td className="r">{rupees(tot.cost)}</td>}<td /><td className="r">{rupees(tot.mrp)}</td><td className="r">{rupees(tot.net)}</td>
            {costs && <td className="r">{pct(tot.net > 0 ? ((tot.net - tot.cost) / tot.net) * 100 : null)}</td>}</tr></tfoot>
        </table>
        {left.length > 0 && <p className="mt-3"><b>Not in our scope:</b> {left.map((i) => `${i.item_code || ''} ${i.name}`.trim()).join(', ')}</p>}
        {p.summary.requirements?.length ? <div className="mt-3"><b>Priced to these requirements:</b><ul className="ml-4 list-disc">{p.summary.requirements.map((r, k) => <li key={k}>{r}</li>)}</ul></div> : null}
        {p.questions.some((q) => q.status === 'open') && <p className="mt-3"><b>Open questions:</b> {p.questions.filter((q) => q.status === 'open').length}. Prices assume the stated answers until the designer confirms.</p>}
      </div>
    </div>
  );
}
