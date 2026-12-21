'use client';

// Planned against real cost for one order. Only costing people get a row back; everyone else sees nothing.
import { useEffect, useState } from 'react';
import { Card } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { money } from '@/lib/sales';
import { hm, type CostActual } from '@/lib/floor';

export default function OrderRealCost({ orderId }: { orderId: string }) {
  const [c, setC] = useState<CostActual | null>(null);
  useEffect(() => {
    supabase.from('order_cost_actual').select('*').eq('order_id', orderId).maybeSingle().then(({ data }) => setC(data as CostActual | null));
  }, [orderId]);
  if (!c) return null;
  const real = Number(c.material_cost) + Number(c.labour_cost) + Number(c.outside_cost);
  const sale = Number(c.amount_untaxed || 0);
  const row = (k: string, v: React.ReactNode, strong?: boolean) => (
    <div className={`flex justify-between gap-2 ${strong ? 'font-semibold' : ''}`}><dt className="text-ms-muted">{k}</dt><dd>{v}</dd></div>
  );
  return (
    <Card title="Planned and real cost">
      <dl className="space-y-1.5 text-sm">
        {row('Planned cost', c.planned_cost != null ? money(c.planned_cost) : '—')}
        {row('Materials given to the factory', money(c.material_cost))}
        {row(`Labour (${hm(c.labour_minutes)})`, money(c.labour_cost))}
        {row('Outside work', money(c.outside_cost))}
        {row('Real cost so far', money(real), true)}
        {c.planned_cost != null && Number(c.planned_cost) > 0 &&
          row('Against plan', <span className={real > Number(c.planned_cost) ? 'text-ms-bad' : 'text-ms-ok'}>{Math.round((100 * real) / Number(c.planned_cost))}%</span>)}
        {sale > 0 && row('Margin so far (before GST)', `${Math.round((100 * (sale - real)) / sale)}%`)}
      </dl>
      <p className="mt-2 text-xs text-ms-muted">Only people with costing access see this. It grows as materials are given, work is done and outside work is billed.</p>
    </Card>
  );
}
