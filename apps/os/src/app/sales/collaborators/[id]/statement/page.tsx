'use client';

// Yearly statement for one collaborator (April–March): orders their clients placed, business, tier, points and projects.
// Printable; shows values before GST and never any cost.

import { useParams } from 'next/navigation';
import { useEffect, useState } from 'react';
import { Button, Notice, Select } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { money, rpcError, when } from '@/lib/sales';
import { SITE_STAGES } from '@/components/sales/Loyalty';

interface St {
  contact: { name: string; salutation: string | null; city: string | null }; from: string; to: string; business: number;
  tier: { name: string } | null; enquiries: number; points_earned: number; points_used: number; points_balance: number;
  orders: { number: string; date: string; client: string | null; value: number; paid: boolean; project: string | null }[];
  projects: { name: string; city: string | null; stage: string | null; status: string }[];
  rewards: { reward: string; points: number; date: string }[];
}

export default function StatementPage() {
  const { id } = useParams<{ id: string }>();
  const now = new Date(); const fyNow = now.getMonth() >= 3 ? now.getFullYear() : now.getFullYear() - 1;
  const [fy, setFy] = useState(fyNow);
  const [s, setS] = useState<St | null>(null);
  const [err, setErr] = useState('');
  useEffect(() => {
    supabase.rpc('os_collab_statement', { p_contact: id, p_fy_start: `${fy}-04-01` }).then(({ data, error }) => {
      if (error) setErr(rpcError(error)); else setS(data as St);
    });
  }, [id, fy]);
  if (err) return <Notice tone="bad">{err}</Notice>;
  if (!s) return <p className="text-sm text-ms-muted">Loading…</p>;
  return (
    <div className="mx-auto max-w-3xl bg-white p-6 text-sm text-black print:p-0">
      <div className="mb-4 flex items-center justify-between print:hidden">
        <Select value={String(fy)} onChange={(e) => setFy(Number(e.target.value))}>
          {[0, 1, 2].map((i) => <option key={i} value={fyNow - i}>{`${fyNow - i}-${String(fyNow - i + 1).slice(2)}`}</option>)}
        </Select>
        <Button onClick={() => window.print()}>Print or save as PDF</Button>
      </div>
      <h1 className="text-xl font-bold">Minimal Stroke · Collaboration statement</h1>
      <p className="mb-4 text-xs">{when(s.from, false)} to {when(s.to, false)}</p>
      <p className="text-base font-semibold">{[s.contact.salutation, s.contact.name].filter(Boolean).join(' ')}</p>
      <p className="mb-4 text-xs">{s.contact.city || ''}</p>
      <div className="mb-5 grid grid-cols-4 gap-2 text-center">
        {[['Business (before GST)', money(s.business)], ['Tier', s.tier?.name || '—'], ['Clients introduced', String(s.enquiries)], ['Reward points', `${s.points_balance}`]].map(([l, v]) => (
          <div key={l} className="rounded border border-gray-300 p-2"><div className="text-[11px] text-gray-500">{l}</div><div className="font-bold">{v}</div></div>
        ))}
      </div>
      <h2 className="mb-1 font-semibold">Orders</h2>
      <table className="mb-5 w-full border-collapse text-xs">
        <thead><tr className="border-b border-gray-400 text-left"><th className="py-1">Date</th><th>Order</th><th>Client</th><th>Project</th><th className="text-right">Value</th><th className="text-right">Paid</th></tr></thead>
        <tbody>{s.orders.length === 0 ? <tr><td colSpan={6} className="py-2 text-gray-500">No orders this year.</td></tr> : s.orders.map((o) => (
          <tr key={o.number} className="border-b border-gray-200"><td className="py-1">{when(o.date, false)}</td><td>{o.number}</td><td>{o.client || '—'}</td><td>{o.project || '—'}</td>
            <td className="text-right">{money(o.value)}</td><td className="text-right">{o.paid ? 'Yes' : 'Not yet'}</td></tr>))}</tbody>
      </table>
      <h2 className="mb-1 font-semibold">Reward points</h2>
      <p className="mb-1 text-xs">Earned this year {s.points_earned} · used {s.points_used} · balance {s.points_balance}</p>
      {s.rewards.length > 0 && <ul className="mb-5 list-disc pl-5 text-xs">{s.rewards.map((r, i) => <li key={i}>{when(r.date, false)}: {r.reward} ({r.points} points)</li>)}</ul>}
      <h2 className="mb-1 mt-4 font-semibold">Projects</h2>
      {s.projects.length === 0 ? <p className="text-xs text-gray-500">No projects recorded.</p> : (
        <ul className="list-disc pl-5 text-xs">{s.projects.map((p, i) => <li key={i}>{p.name}{p.city ? `, ${p.city}` : ''} · {p.stage ? SITE_STAGES[p.stage] : p.status}</li>)}</ul>
      )}
      <p className="mt-8 text-[11px] text-gray-500">Thank you for working with us. Values are before GST.</p>
    </div>
  );
}
