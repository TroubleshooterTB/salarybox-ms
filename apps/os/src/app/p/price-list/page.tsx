'use client';

// Your price list or catalogue as a PDF, for the brands you sell. Owners see their own price after discount; their
// staff see MRP only. It is made from our live catalogue, and price changes already announced print with their date.
import { useEffect, useState } from 'react';
import { Button, PageHeader, Select, Toggle } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { loadCompany, type CompanyProfile } from '@/lib/dispatch';
import CatalogueSheet, { type SheetItem } from '@/components/catalogue/CatalogueSheet';
import { usePartner } from '../PartnerShell';

export default function PartnerPriceList() {
  const { home } = usePartner();
  const [data, setData] = useState<{ partner: string; owner: boolean; items: (SheetItem & { brand_id: string })[] } | null>(null);
  const [co, setCo] = useState<CompanyProfile | null>(null);
  const [brand, setBrand] = useState('');
  const [layout, setLayout] = useState<'catalogue' | 'list'>('list');
  const [showNet, setShowNet] = useState(true);
  useEffect(() => {
    Promise.all([supabase.rpc('os_partner_price_list', { p_brand: brand || null }), loadCompany()])
      .then(([a, c]) => { setData((a.data as typeof data) || { partner: '', owner: false, items: [] }); setCo(c); });
  }, [brand]);
  const owner = !!data?.owner;
  return (
    <>
      <div className="no-print print:hidden">
        <PageHeader title="Price list" subtitle={owner ? 'MRP and your price, ready to print or save as PDF. Turn your price off to print an MRP-only list for customers.' : 'MRP list, ready to print or save as PDF.'} />
        <div className="mb-4 flex flex-wrap items-center gap-3">
          {home.brands.length > 1 && (
            <Select className="w-52" value={brand} onChange={(e) => setBrand(e.target.value)}>
              <option value="">All my brands</option>{home.brands.map((b) => <option key={b.brand_id} value={b.brand_id}>{b.brand}</option>)}
            </Select>
          )}
          <Select className="w-52" value={layout} onChange={(e) => setLayout(e.target.value as 'catalogue' | 'list')}>
            <option value="list">Price list (compact)</option><option value="catalogue">Catalogue (big photos)</option>
          </Select>
          {owner && <Toggle checked={showNet} onChange={setShowNet} label="Show my price" />}
          <div className="flex-1" />
          <Button variant="accent" disabled={!data?.items.length} onClick={() => window.print()}>Print / Save PDF</Button>
        </div>
      </div>
      {data && <CatalogueSheet title={layout === 'list' ? 'Price list' : 'Catalogue'} subtitle={owner && showNet ? `For ${data.partner}` : undefined}
        co={co} items={data.items} layout={layout} prices net={owner && showNet} />}
    </>
  );
}
