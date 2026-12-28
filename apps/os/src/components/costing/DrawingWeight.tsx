'use client';

// Weight from the drawing: the frame members the AI read off the drawing, each editable, with kilograms worked out here
// from section × length × count × metal. Sizes the drawing does not show are marked so he checks them. "Compare with the
// sheet" sends the total per metal to the same check panel as the paper and voice figures; nothing changes until he uses it.
import { useMemo } from 'react';
import { Card, Notice } from '@ms/ui/components';
import { Plus, Ruler, X } from 'lucide-react';
import { METALS, SHAPES, memberKg, type Metal, type Shape } from '@/lib/frameWeight';
import { useLang } from '@/lib/costingLang';

export interface Member { part: string; material: Metal; shape: Shape; size: string; length_mm: number; count: number;
  size_from: 'written' | 'measured' | 'assumed'; length_from: 'written' | 'measured' | 'assumed'; written: string }

const kgFmt = (n: number) => n.toLocaleString('en-IN', { maximumFractionDigits: 3, minimumFractionDigits: 3 });

export default function DrawingWeight({ rows, setRows, overall, unclear, source, onClose, onSend }: {
  rows: Member[]; setRows: (r: Member[]) => void; overall: string | null; unclear: string[]; source: string;
  onClose: () => void; onSend: (totals: { group: Metal; kg: number; parts: number }[]) => void }) {
  const { t } = useLang();
  const set = (i: number, p: Partial<Member>) => setRows(rows.map((r, k) => (k === i ? { ...r, ...p,
    ...(p.size !== undefined ? { size_from: 'written' as const } : {}), ...(p.length_mm !== undefined ? { length_from: 'written' as const } : {}) } : r)));
  const totals = useMemo(() => METALS.map((m) => {
    const mine = rows.filter((r) => r.material === m.code);
    return { group: m.code, kg: mine.reduce((n, r) => n + (memberKg(r) || 0), 0), parts: mine.length };
  }).filter((x) => x.parts > 0), [rows]);
  const bad = rows.filter((r) => memberKg(r) == null).length;
  const guessed = rows.filter((r) => r.size_from === 'assumed' || r.length_from === 'assumed').length;
  const cell = 'rounded-ms border border-ms-line bg-ms-surface px-1.5 py-1 text-sm';
  const mark = (f: Member['size_from']) => (f === 'assumed' ? 'border-ms-warn bg-ms-warn/10' : f === 'measured' ? 'border-ms-accent/50' : '');
  return (
    <Card title={<span className="flex items-center gap-1.5"><Ruler className="h-4 w-4 text-ms-accent" />{t('dw_title')}</span>}
      subtitle={`${t('dw_sub')} · ${source}${overall ? ` · ${overall}` : ''}`}
      actions={<button className="text-ms-muted hover:text-ms-ink" aria-label="Close" onClick={onClose}><X className="h-4 w-4" /></button>}>
      <div className="mb-2 flex flex-wrap gap-3 text-[11px] text-ms-muted">
        <span><span className="mr-1 inline-block h-2.5 w-2.5 rounded-sm border border-ms-line align-middle" />{t('dw_written')}</span>
        <span><span className="mr-1 inline-block h-2.5 w-2.5 rounded-sm border border-ms-accent/50 align-middle" />{t('dw_measured')}</span>
        <span><span className="mr-1 inline-block h-2.5 w-2.5 rounded-sm border border-ms-warn bg-ms-warn/10 align-middle" />{t('dw_assumed')}</span>
      </div>
      {/* two lines per part so it fits the narrow middle column: the part, then its section, size, length and count */}
      <div className="divide-y divide-ms-line/60 border-y border-ms-line/60">
        {rows.map((r, i) => {
          const kg = memberKg(r);
          return (
            <div key={i} className="py-2">
              <div className="flex items-center gap-2">
                <input className={`${cell} min-w-0 flex-1 font-semibold`} aria-label={t('dw_part')} value={r.part} onChange={(e) => set(i, { part: e.target.value })} />
                <span className={`w-20 text-right text-sm font-semibold tabular-nums ${kg == null ? 'text-ms-bad' : ''}`}>{kg == null ? '?' : `${kgFmt(kg)} kg`}</span>
                <button className="text-ms-muted hover:text-ms-bad" aria-label="Remove" onClick={() => setRows(rows.filter((_, k) => k !== i))}><X className="h-4 w-4" /></button>
              </div>
              <div className="mt-1 flex flex-wrap items-center gap-1.5 text-xs text-ms-muted">
                <select className={`${cell} w-16`} aria-label={t('dw_metal')} value={r.material} onChange={(e) => set(i, { material: e.target.value as Metal })}>
                  {METALS.map((m) => <option key={m.code} value={m.code}>{m.code.toUpperCase()}</option>)}</select>
                <select className={`${cell} w-28`} aria-label={t('dw_shape')} value={r.shape} onChange={(e) => set(i, { shape: e.target.value as Shape })}>
                  {SHAPES.map((sh) => <option key={sh.code} value={sh.code}>{sh.label}</option>)}</select>
                <input className={`${cell} w-24 ${mark(r.size_from)}`} aria-label={t('dw_size')} value={r.size} placeholder={SHAPES.find((sh) => sh.code === r.shape)?.hint}
                  onChange={(e) => set(i, { size: e.target.value })} />
                <span>×</span>
                <input className={`${cell} w-20 text-right ${mark(r.length_from)}`} aria-label={t('dw_len')} inputMode="decimal" value={r.length_mm || ''}
                  onChange={(e) => set(i, { length_mm: Number(e.target.value) || 0 })} /><span>mm ×</span>
                <input className={`${cell} w-12 text-right`} aria-label={t('dw_count')} inputMode="numeric" value={r.count || ''}
                  onChange={(e) => set(i, { count: Math.max(0, Math.floor(Number(e.target.value) || 0)) })} /><span>{t('dw_count')}</span>
              </div>
              {r.written && <div className="mt-0.5 text-[11px] text-ms-muted">“{r.written}”</div>}
            </div>
          );
        })}
      </div>
      {totals.map((x) => (
        <div key={x.group} className="flex justify-between border-b border-ms-line py-1.5 text-sm font-semibold">
          <span>{METALS.find((m) => m.code === x.group)?.label} · {x.parts} {t('dw_parts')}</span><span className="tabular-nums">{kgFmt(x.kg)} kg</span>
        </div>
      ))}
      <button className="mt-2 inline-flex items-center gap-1 text-sm text-ms-accent hover:underline"
        onClick={() => setRows([...rows, { part: '', material: rows[0]?.material || 'al', shape: 'square', size: '', length_mm: 0, count: 1, size_from: 'written', length_from: 'written', written: '' }])}>
        <Plus className="h-4 w-4" />{t('dw_add')}</button>
      {guessed > 0 && <Notice tone="warn">{guessed} × {t('dw_guessed')}</Notice>}
      {bad > 0 && <Notice tone="bad">{bad} × {t('dw_bad')}</Notice>}
      {unclear.length > 0 && <Notice tone="warn">{t('paper_unclear')}: {unclear.join(' · ')}</Notice>}
      <p className="mt-2 text-xs text-ms-muted">{t('dw_net')}</p>
      <div className="mt-3 flex gap-2">
        <button className="rounded-ms bg-ms-ink px-3 py-1.5 text-sm font-semibold text-ms-bg hover:opacity-90 disabled:opacity-40"
          disabled={!totals.length || bad > 0} onClick={() => onSend(totals)}>{t('dw_send')}</button>
        <button className="rounded-ms border border-ms-line px-3 py-1.5 text-sm" onClick={onClose}>✕</button>
      </div>
    </Card>
  );
}
