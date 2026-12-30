'use client';

// Printable quote (A4; use the browser's "Save as PDF"), design A "classic" chosen by the GM for retail quotes.
// Prints only what the quote's display ticks allow.
// Material-selection pages: one page per material set, with swatches, only for slots that were chosen.
// Each item prints one size only: the size boxes of the line (else the catalogue size). Size lines inside the
// catalogue text are left out, and the payment line comes from the payment terms chosen on the quote.

import { useParams } from 'next/navigation';
import { useEffect, useMemo, useState } from 'react';
import { Button } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { useSignedUrlsChecked } from '@/lib/files';
import { type QuoteRow, QUOTE_TYPE, money, useSalesSettings } from '@/lib/sales';
import { type Dims, type TopRule, fillTerms, hasSize, sizeText, stripSizes, topText } from '@/lib/quoteGuard';

type Q = QuoteRow & {
  salesperson_phone: string | null; salesperson_title: string | null; contact_gstin: string | null;
  show_gst: boolean; show_total: boolean; show_unit_discounted: boolean; show_discount_total: boolean; cover_page: boolean;
  advance_pct: number | null; notes: string | null; price_includes_gst: boolean;
};
interface Line {
  id: string; line_kind: string; description: string | null; qty: number; unit_mrp: number | null; discount_pct: number;
  amount: number | null; option_group: string | null; customisation_note: string | null; placement: string | null; gst_rate: number;
  image_path: string | null; dims: Dims | null;
  product: { name: string; code: string | null; legacy_code: string | null; image_path: string | null; brand: { name: string } | null;
    dims: Dims | null; top_rule: TopRule | null; spec_text: string | null; description: string | null } | null;
  brand: { name: string } | null;
}
interface MSet { id: string; line_id: string; qty: number; sort: number; note: string | null; choices: { slot_key: string; finish: Finish | null }[] }
interface Finish { id: string; name: string; code: string | null; maker: string | null; image_path: string | null }
interface Slot { key: string; name: string; sort: number }
interface PrintSettings { company: { legal_name?: string; gstin?: string | null; address?: string | null; city?: string | null; phone?: string | null; email?: string | null } | null; terms: string[] | null }

const fmtDate = (d: string | null) => (d ? new Date(d).toLocaleDateString('en-IN', { day: '2-digit', month: 'short', year: 'numeric' }) : '—');

export default function PrintQuote() {
  const { id } = useParams<{ id: string }>();
  const settings = useSalesSettings();
  const [q, setQ] = useState<Q | null>(null);
  const [lines, setLines] = useState<Line[]>([]);
  const [sets, setSets] = useState<MSet[]>([]);
  const [slots, setSlots] = useState<Slot[]>([]);
  const [ps, setPs] = useState<PrintSettings | null>(null);
  const [error, setError] = useState('');
  const [payment, setPayment] = useState('');

  useEffect(() => {
    (async () => {
      const [qq, ln, sl, st] = await Promise.all([
        supabase.from('sales_quote_list').select('*').eq('id', id).maybeSingle(),
        supabase.from('quote_lines').select('*, brand:brands(name), product:products(name, code, legacy_code, image_path, dims, top_rule, spec_text, description, brand:brands(name))').eq('quote_id', id).order('sort'),
        supabase.from('material_slots').select('key, name, sort').order('sort'),
        supabase.rpc('os_quote_print_settings'),
      ]);
      supabase.rpc('os_quote_guard', { p_quote: id }).then(({ data }) => setPayment(((data as { terms_text: string | null } | null)?.terms_text) || ''));
      if (!qq.data) { setError('This quote doesn’t exist or you can’t see it.'); return; }
      setQ(qq.data as Q);
      const ls = (ln.data as Line[]) || [];
      setLines(ls);
      setSlots((sl.data as Slot[]) || []);
      setPs((st.data as PrintSettings) || null);
      if (ls.length) {
        const { data } = await supabase.from('quote_line_material_sets')
          .select('id, line_id, qty, sort, note, choices:quote_material_choices(slot_key, finish:finish_options(id, name, code, maker, image_path))')
          .in('line_id', ls.map((l) => l.id)).order('sort');
        setSets((data as unknown as MSet[]) || []);
      }
    })();
  }, [id]);

  const cat = useSignedUrlsChecked('os-catalogue', [
    ...lines.map((l) => l.product?.image_path),
    ...sets.flatMap((s) => s.choices.map((c) => c.finish?.image_path)),
  ]);
  const mine = useSignedUrlsChecked('os-files', lines.map((l) => l.image_path));
  const imgs = cat.urls;
  const own = mine.urls;
  const [broken, setBroken] = useState<string[]>([]);
  const onBroken = (what: string) => () => setBroken((b) => (b.includes(what) ? b : [...b, what]));
  const problems = [...cat.problems, ...mine.problems, ...broken.map((b) => `${b}: picture link opened but the image did not load`)];
  // The line's own picture (photo, render or drawing) first, else the catalogue picture
  const pic = (l: Line) => (l.image_path && own[l.image_path]) || (l.product?.image_path && imgs[l.product.image_path]) || null;
  const brand = settings.brands.find((b) => b.id === q?.brand_id);
  const slotName = useMemo(() => Object.fromEntries(slots.map((s) => [s.key, s.name])), [slots]);
  const slotSort = useMemo(() => Object.fromEntries(slots.map((s) => [s.key, s.sort])), [slots]);

  if (error) return <p className="text-sm">{error}</p>;
  if (!q) return <p className="text-sm text-ms-muted">Loading…</p>;

  const isSelection = q.quote_type === 'selection';
  const products = lines.filter((l) => l.line_kind === 'product');
  const totalMrp = products.reduce((a, l) => a + Number(l.qty) * Number(l.unit_mrp || 0), 0);
  const total = Number(q.amount_total || 0);
  const discountTotal = products.reduce((a, l) => a + Number(l.qty) * Number(l.unit_mrp || 0) - Number(l.amount || 0), 0);
  const gst = Number(q.amount_total || 0) - Number(q.amount_untaxed || 0);
  const company = ps?.company || {};
  const filledTerms = fillTerms(ps?.terms || [], {
    validUntil: fmtDate(q.valid_until), advancePct: Number(q.advance_pct ?? 50), gstIncl: q.price_includes_gst,
    brand: q.brand_name || 'Minimal Stroke', payment,
    validityDays: q.valid_until && q.quote_date ? String(Math.round((+new Date(q.valid_until) - +new Date(q.quote_date)) / 864e5)) : '15',
  });
  // One size per item: the line's own size boxes, else the catalogue size (unless old text already carries a size)
  const hasOwn = (l: Line) => !!l.dims && Object.keys(l.dims).some((k) => k !== 'why' && l.dims![k] !== '' && l.dims![k] != null);
  const sizeOf = (l: Line) => (hasOwn(l) ? sizeText(l.dims) : hasSize(l.description) ? '' : sizeText(l.product?.dims));
  const topOf = (l: Line) => (l.product?.top_rule && hasOwn(l) ? topText(l.dims, l.product.top_rule.material) : '');
  const nameOf = (l: Line) => (l.product && hasOwn(l) ? l.product.name : l.description || l.product?.name);
  const specOf = (l: Line) => (l.product && (hasOwn(l) || (l.description || '').trim() === l.product.name.trim()) ? stripSizes(l.product.spec_text || l.product.description) : '');
  const setsFor = (lineId: string) => sets.filter((s) => s.line_id === lineId && s.choices.length > 0);
  const materialPages = products.flatMap((l) => setsFor(l.id).map((s, i, arr) => ({ line: l, set: s, n: i + 1, of: arr.length })));
  const showUnitDisc = q.show_unit_discounted && products.some((l) => Number(l.discount_pct) > 0);
  const showDiscCol = products.some((l) => Number(l.discount_pct) > 0);
  const docTitle = isSelection ? 'Selection quotation' : 'Quotation';

  const Logo = () => (
    <div className="text-[22px] font-extrabold lowercase leading-none tracking-tight">
      {q.brand_name || 'Minimal Stroke'}<span className="ml-0.5 inline-block h-1.5 w-1.5 rounded-full bg-[#e8452c]" />
    </div>
  );
  const Header = () => (
    <div className="flex items-end justify-between border-b-2 border-black pb-3">
      <div>
        <Logo />
        <div className="mt-1 text-[9px] leading-snug text-neutral-500">
          {[company.legal_name || 'Minimal Stroke Studio Pvt. Ltd.', company.address, company.gstin ? `GSTIN ${company.gstin}` : null].filter(Boolean).join(' · ')}
        </div>
      </div>
      <div className="text-[26px] font-light uppercase tracking-[0.08em]">{docTitle}</div>
    </div>
  );
  const SmallHeader = ({ line }: { line: Line }) => (
    <div className="flex items-center justify-between border-b-2 border-black pb-3">
      <Logo />
      <div className="text-right text-[9px] text-neutral-500">Material selection · {q.number || q.legacy_number} · {q.contact_name}{line.placement ? ` · ${line.placement}` : ''}</div>
    </div>
  );
  const Footer = ({ page }: { page: string }) => (
    <div className="mt-8 border-t border-neutral-200 pt-1.5 text-[8px] text-neutral-400">
      {[brand?.website, brand?.instagram, company.phone, company.email].filter(Boolean).join(' · ')}{page ? ` · ${page}` : ''}
    </div>
  );

  return (
    <div className="quote-print">
      <style>{`
        @page { size: A4; margin: 12mm; }
        @media print { .no-print { display: none !important; } .page-break { break-before: page; } body { background: white; } }
        .quote-print { color: #111; background: white; font-size: 11px; }
        .sheet { max-width: 186mm; margin: 0 auto; background: white; }
        @media screen { .sheet { padding: 14mm 12mm; box-shadow: 0 1px 6px rgba(0,0,0,.12); margin-bottom: 16px; } }
      `}</style>

      {problems.length > 0 && (
        <div className="no-print mb-3 rounded-md border border-amber-300 bg-amber-50 p-3 text-xs text-amber-900">
          <div className="font-semibold">{problems.length} picture{problems.length === 1 ? '' : 's'} could not be opened. Please send this message to the GM or use Report a problem:</div>
          <ul className="mt-1 list-disc pl-4">{problems.slice(0, 5).map((p, i) => <li key={i} className="break-all">{p}</li>)}</ul>
        </div>
      )}
      <div className="no-print mb-4 flex items-center justify-between gap-3">
        <p className="text-sm text-ms-muted">Use “Save as PDF” in the print window. Phone and email are never printed.</p>
        <Button variant="accent" onClick={() => window.print()}>Print / Save PDF</Button>
      </div>

      {q.cover_page && (
        <div className="sheet flex min-h-[250mm] flex-col justify-between">
          <div className="text-[11px] uppercase tracking-[0.3em] text-neutral-500">{docTitle}</div>
          <div>
            <div className="text-6xl font-extrabold tracking-tight">{q.brand_name}</div>
            {brand?.tagline && <div className="mt-3 text-sm uppercase tracking-[0.25em] text-neutral-500">{brand.tagline}</div>}
            <div className="mt-10 text-lg">Prepared for <span className="font-bold">{q.contact_name}</span></div>
            {q.city && <div className="text-sm text-neutral-600">{q.city}</div>}
          </div>
          <div className="flex justify-between text-xs text-neutral-600">
            <span>{q.number || q.legacy_number} · {fmtDate(q.quote_date)}</span>
            <span>Created by {q.salesperson_name}{brand?.instagram ? ` · ${brand.instagram}` : ''}</span>
          </div>
        </div>
      )}

      <div className={`sheet ${q.cover_page ? 'page-break' : ''}`}>
        <Header />
        <div className="mt-4 grid grid-cols-2 gap-3">
          <div className="rounded-md border border-neutral-200 p-3">
            <div className="text-[8px] uppercase tracking-widest text-neutral-400">For</div>
            <div className="text-sm font-bold">{q.contact_name || '—'}</div>
            {q.city && <div>{q.city}</div>}
            {q.contact_gstin && <div className="text-[10px] text-neutral-500">GSTIN {q.contact_gstin}</div>}
          </div>
          <div className="rounded-md border border-neutral-200 p-3 text-[10px]">
            {[
              ['Quote no.', `${q.number || q.legacy_number}${q.revision ? ` (rev ${q.revision})` : ''}`],
              ['Date', fmtDate(q.quote_date)],
              ['Valid until', fmtDate(q.valid_until)],
              ['Prepared by', `${q.salesperson_name || ''}${q.salesperson_phone ? ` · ${q.salesperson_phone}` : ''}`],
            ].map(([k, v]) => (
              <div key={k} className="flex justify-between gap-3 py-px"><span className="text-neutral-400">{k}</span><span className="text-right">{v}</span></div>
            ))}
          </div>
        </div>

        <div className="overflow-x-auto print:overflow-visible"><table className="mt-5 w-full border-collapse text-[11px]">
          <thead>
            <tr className="whitespace-nowrap border-b border-neutral-300 text-left text-[9px] uppercase tracking-wider text-neutral-500">
              <th className="w-6 py-1.5">#</th><th className="w-24">Picture</th><th>Product</th>
              <th className="pl-4 text-right">Qty</th><th className="pl-4 text-right">MRP / unit</th>
              {showDiscCol && <th className="pl-4 text-right">Disc.</th>}
              {showUnitDisc && <th className="pl-4 text-right">Price / unit</th>}
              <th className="pl-4 text-right">Amount</th>
            </tr>
          </thead>
          <tbody>
            {(() => {
              let n = 0;
              let lastGroup: string | null = null;
              let lastSection = '';
              return lines.map((l) => {
                if (l.line_kind === 'section') {
                  lastSection = (l.description || '').trim().toLowerCase();
                  return <tr key={l.id}><td colSpan={8} className="pb-1 pt-3 text-[11px] font-bold uppercase tracking-wide">{l.description}</td></tr>;
                }
                if (l.line_kind === 'note') {
                  return <tr key={l.id}><td /><td /><td colSpan={6} className="py-1 italic text-neutral-600">{l.description}</td></tr>;
                }
                n += 1;
                // Label an option only when a section heading above it doesn't already name it
                const groupRow = isSelection && l.option_group && l.option_group !== lastGroup
                  && l.option_group.trim().toLowerCase() !== lastSection;
                lastGroup = l.option_group;
                const lineBrand = l.product?.brand?.name || l.brand?.name;
                const lsets = setsFor(l.id);
                const unitNet = Number(l.unit_mrp || 0) * (1 - Number(l.discount_pct) / 100);
                return [
                  groupRow ? <tr key={l.id + 'g'}><td colSpan={8} className="pt-3 text-[10px] font-bold uppercase tracking-widest text-neutral-500">{l.option_group}</td></tr> : null,
                  <tr key={l.id} className="break-inside-avoid border-b border-neutral-100 align-top">
                    <td className="py-2 text-neutral-400">{n}</td>
                    <td className="py-2">
                      {pic(l) ? <img src={pic(l)!} alt="" onError={onBroken(l.description || l.product?.name || 'line')} className="h-20 w-20 rounded bg-neutral-50 object-contain" />
                        : (l.image_path || l.product?.image_path) ? <div className="flex h-20 w-20 items-center justify-center rounded bg-neutral-50 text-[8px] text-neutral-400">Loading…</div> : null}
                    </td>
                    <td className="py-2 pr-2">
                      <div className="whitespace-pre-wrap font-semibold">
                        {lineBrand && lineBrand !== q.brand_name ? `[${lineBrand}] ` : ''}{nameOf(l)}
                      </div>
                      {specOf(l) && <div className="whitespace-pre-line text-[10px] text-neutral-600">{specOf(l)}</div>}
                      {sizeOf(l) && <div className="font-semibold text-neutral-800">Size: {sizeOf(l)}</div>}
                      {topOf(l) && <div className="font-semibold text-neutral-800">{topOf(l)}</div>}
                      {l.customisation_note && <div className="text-neutral-600">Customisation: {l.customisation_note}</div>}
                      {l.placement && <div className="text-neutral-600">Placement: {l.placement}</div>}
                      {lsets.length > 0 && (
                        <div className="mt-0.5 text-[10px] text-neutral-600">
                          {lsets.map((s, i) => (
                            <div key={s.id}>
                              {lsets.length > 1 ? `Finish choice ${i + 1} (${Number(s.qty)} piece${Number(s.qty) === 1 ? '' : 's'}): ` : 'Materials: '}
                              {s.choices.sort((a, b) => (slotSort[a.slot_key] || 0) - (slotSort[b.slot_key] || 0))
                                .map((c) => `${slotName[c.slot_key] || c.slot_key} ${c.finish?.name || ''}`).join(' · ')}
                            </div>
                          ))}
                        </div>
                      )}
                    </td>
                    <td className="whitespace-nowrap py-2 pl-4 text-right">{Number(l.qty)}</td>
                    <td className="whitespace-nowrap py-2 pl-4 text-right">{money(l.unit_mrp)}</td>
                    {showDiscCol && <td className="whitespace-nowrap py-2 pl-4 text-right">{Number(l.discount_pct) ? `${Number(l.discount_pct)}%` : ''}</td>}
                    {showUnitDisc && <td className="whitespace-nowrap py-2 pl-4 text-right">{money(unitNet)}</td>}
                    <td className="whitespace-nowrap py-2 pl-4 text-right font-semibold">{money(l.amount)}</td>
                  </tr>,
                ];
              });
            })()}
          </tbody>
        </table></div>

        {!isSelection && (
          <div className="mt-4 flex justify-end">
            <table className="w-72 text-[11px]">
              <tbody>
                {q.show_discount_total && discountTotal > 0 && <>
                  <tr><td className="py-0.5 text-neutral-600">Total MRP</td><td className="text-right">{money(totalMrp)}</td></tr>
                  <tr><td className="py-0.5 text-neutral-600">Discount</td><td className="text-right">− {money(discountTotal)}</td></tr>
                </>}
                {q.show_gst && <>
                  <tr><td className="py-0.5 text-neutral-600">Taxable value</td><td className="text-right">{money(q.amount_untaxed)}</td></tr>
                  <tr><td className="py-0.5 text-neutral-600">GST</td><td className="text-right">{money(gst)}</td></tr>
                </>}
              </tbody>
            </table>
          </div>
        )}
        {!isSelection && q.show_total && (
          <div className="mt-3 flex justify-end">
            <div className="w-72 rounded-md bg-[#121316] px-4 py-3 text-white" style={{ printColorAdjust: 'exact', WebkitPrintColorAdjust: 'exact' }}>
              <div className="flex items-baseline justify-between"><span className="text-sm">Total {q.price_includes_gst ? '(incl. GST)' : ''}</span><span className="text-lg font-extrabold">{money(total)}</span></div>
              {q.advance_pct != null && <div className="mt-0.5 text-[10px] text-neutral-300">Advance to confirm ({Number(q.advance_pct)}%): {money(total * Number(q.advance_pct) / 100)}</div>}
            </div>
          </div>
        )}
        {isSelection && <p className="mt-3 text-[10px] text-neutral-600">This is a selection quotation: each option is priced separately so you can choose. A final quotation follows your choice.</p>}

        {q.notes && <div className="mt-4 whitespace-pre-wrap rounded border border-neutral-300 p-2">{q.notes}</div>}

        {(ps?.terms || []).length > 0 && (
          <div className="mt-6 break-inside-avoid">
            <div className="mb-1 text-[10px] font-bold uppercase tracking-wider">Terms</div>
            <ol className="list-decimal space-y-0.5 pl-4 text-[10px] text-neutral-700">
              {filledTerms.map((t, i) => <li key={i}>{t}</li>)}
            </ol>
          </div>
        )}
        <Footer page={materialPages.length ? `Page 1 of ${1 + materialPages.length}` : ''} />
      </div>

      {materialPages.map(({ line, set, n, of }, pi) => (
        <div key={set.id} className="sheet page-break">
          <SmallHeader line={line} />
          <div className="mt-4 text-lg font-bold">
            {nameOf(line)}
            <span className="ml-1.5 text-[11px] font-normal text-neutral-500">· {of > 1 ? `finish choice ${n}, ` : ''}{Number(set.qty)} piece{Number(set.qty) === 1 ? '' : 's'}</span>
          </div>
          {(sizeOf(line) || topOf(line)) && <div className="text-[11px] font-semibold text-neutral-700">{[sizeOf(line) && `Size: ${sizeOf(line)}`, topOf(line)].filter(Boolean).join(' · ')}</div>}
          {pic(line) ? (
            <div className="mt-3 flex h-[110mm] items-center justify-center overflow-hidden rounded-lg border border-neutral-200 bg-white">
              <img src={pic(line)!} alt="" onError={onBroken(line.description || line.product?.name || 'line')} className="h-full w-full object-contain" />
            </div>
          ) : (
            <div className="mt-4 flex h-[30mm] items-center justify-center rounded-lg border border-dashed border-neutral-300 text-[10px] text-neutral-400">
              No picture of this product yet
            </div>
          )}
          <div className="mt-4 grid grid-cols-2 gap-2.5">
            {set.choices.sort((a, b) => (slotSort[a.slot_key] || 0) - (slotSort[b.slot_key] || 0)).map((c) => (
              <div key={c.slot_key} className="flex break-inside-avoid items-center gap-3 rounded-md border border-neutral-200 p-2">
                <div className="flex h-12 w-12 shrink-0 items-center justify-center overflow-hidden rounded-full border border-neutral-200 bg-neutral-100 text-[11px] font-bold text-neutral-400">
                  {c.finish?.image_path && imgs[c.finish.image_path]
                    ? <img src={imgs[c.finish.image_path]} alt="" className="h-full w-full object-cover" />
                    : (c.finish?.name || '?').slice(0, 2).toUpperCase()}
                </div>
                <div className="min-w-0">
                  <div className="text-[9px] uppercase tracking-wider text-neutral-500">{slotName[c.slot_key] || c.slot_key}</div>
                  <div className="font-semibold">{c.finish?.name}</div>
                  <div className="text-[10px] text-neutral-500">{[c.finish?.code, c.finish?.maker].filter(Boolean).join(' · ')}</div>
                </div>
              </div>
            ))}
          </div>
          {(line.customisation_note || set.note) && (
            <div className="mt-6 rounded border border-neutral-300 p-2">
              <div className="text-[9px] uppercase tracking-wider text-neutral-500">Customisation details</div>
              <div>{[line.customisation_note, set.note].filter(Boolean).join(' · ')}</div>
            </div>
          )}
          <div className="mt-10 grid grid-cols-2 gap-10 text-[10px] text-neutral-600">
            <div className="border-t border-neutral-400 pt-1">Customer approval</div>
            <div className="border-t border-neutral-400 pt-1">Date</div>
          </div>
          <Footer page={`Page ${pi + 2} of ${1 + materialPages.length}`} />
        </div>
      ))}
      <div className="no-print text-center text-xs text-ms-muted">{QUOTE_TYPE[q.quote_type || ''] || 'Quote'} · {materialPages.length} finish choice page{materialPages.length === 1 ? '' : 's'}</div>
    </div>
  );
}
