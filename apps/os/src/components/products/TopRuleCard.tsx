'use client';

// The Product Designer sets how a glass, stone or wood top sits on this product's frame. Quotes then check the
// top size the salesperson enters against the frame size, and suggest the right one.
import { useEffect, useState } from 'react';
import { Button, Card, Field, Input, Notice, Select } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rpcError } from '@/lib/sales';
import { type TopRule, ruleText } from '@/lib/quoteGuard';

export default function TopRuleCard({ productId, canEdit }: { productId: string; canEdit: boolean }) {
  const [rule, setRule] = useState<TopRule | null>(null);
  const [d, setD] = useState({ material: 'glass', fit: 'overhang', min_mm: '25', max_mm: '75' });
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const [busy, setBusy] = useState(false);
  const [open, setOpen] = useState(false);
  const load = async () => {
    const { data } = await supabase.from('products').select('top_rule').eq('id', productId).maybeSingle();
    const r = (data as { top_rule: TopRule | null } | null)?.top_rule || null;
    setRule(r);
    if (r) setD({ material: r.material, fit: r.fit, min_mm: String(r.min_mm), max_mm: String(r.max_mm) });
  };
  useEffect(() => { load(); }, [productId]); // eslint-disable-line react-hooks/exhaustive-deps
  const save = async (clear = false) => {
    setBusy(true); setMsg(null);
    const { error } = await supabase.rpc('os_product_top_rule_save', { p_id: productId, p: clear ? {} : d });
    setBusy(false);
    if (error) return setMsg({ tone: 'bad', text: rpcError(error) });
    setMsg({ tone: 'ok', text: clear ? 'Removed. Quotes no longer ask for a top size.' : 'Saved. Quotes now check the top size against the frame.' });
    setOpen(false); load();
  };
  return (
    <Card title="Glass, stone or wood top" subtitle="For tables with a separate top. Quotes ask for the top size and check it fits the frame.">
      {msg && <div className="mb-2"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      {rule ? <p className="text-sm">{ruleText(rule)}.</p> : <p className="text-sm text-ms-muted">No top on this product.</p>}
      {canEdit && !open && <Button size="sm" variant="ghost" className="mt-2" onClick={() => setOpen(true)}>{rule ? 'Change' : 'This product has a top'}</Button>}
      {canEdit && open && (
        <div className="mt-3 grid gap-3 sm:grid-cols-2">
          <Field label="Top material"><Select value={d.material} onChange={(e) => setD({ ...d, material: e.target.value })}>
            <option value="glass">Glass</option><option value="stone">Stone</option><option value="wood">Wood</option><option value="other">Other</option>
          </Select></Field>
          <Field label="How it sits on the frame"><Select value={d.fit} onChange={(e) => setD({ ...d, fit: e.target.value })}>
            <option value="overhang">Bigger than the frame</option><option value="flush">Same size as the frame</option><option value="inset">Set in, smaller than the frame</option>
          </Select></Field>
          {d.fit !== 'flush' && <>
            <Field label="At least (mm, each side)"><Input inputMode="numeric" value={d.min_mm} onChange={(e) => setD({ ...d, min_mm: e.target.value.replace(/[^\d.]/g, '') })} /></Field>
            <Field label="At most (mm, each side)"><Input inputMode="numeric" value={d.max_mm} onChange={(e) => setD({ ...d, max_mm: e.target.value.replace(/[^\d.]/g, '') })} /></Field>
          </>}
          <p className="text-xs text-ms-muted sm:col-span-2">Example: a 900 × 600 frame with 50 mm each side takes a 1000 × 700 top.</p>
          <div className="flex gap-2 sm:col-span-2">
            <Button size="sm" disabled={busy} onClick={() => save()}>Save</Button>
            {rule && <Button size="sm" variant="ghost" disabled={busy} onClick={() => save(true)}>No top</Button>}
            <Button size="sm" variant="ghost" onClick={() => setOpen(false)}>Cancel</Button>
          </div>
        </div>
      )}
    </Card>
  );
}
