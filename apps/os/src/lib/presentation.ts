// Project presentations: an architect's or builder's drawing with areas marked on it, two or three options of furniture
// for each area, shown as 16:9 slides on a TV, shared by link, and turned into quotations.
import { type Dims, sizeText } from './quoteGuard';

export type TemplateKey = 'gallery' | 'editorial' | 'dark' | 'natural' | 'technical';

export interface Finish { slot: string; id: string; name: string; code: string | null; family: string | null; image_path: string | null }
export interface DeckItem {
  id?: string; product_id: string | null; description: string | null; qty: number; unit_mrp: number | null;
  dims: Record<string, unknown>; choices: Record<string, string>; note: string | null;
  name?: string | null; code?: string | null; image_path?: string | null; spec?: string | null; brand?: string | null; finishes?: Finish[];
}
export interface DeckOption { id?: string; label?: string; name: string | null; note: string | null; items: DeckItem[] }
export interface Shape { x: number; y: number; w: number; h: number }
export interface DeckArea {
  id?: string; sheet_id: string | null; name: string; color: string; shape: Shape | null; note: string | null;
  render_path: string | null; picked_option_id: string | null; options: DeckOption[];
}
export interface Sheet { id: string; title: string | null; file_path: string; width: number | null; height: number | null }
export interface Deck {
  id: string; title: string; subtitle: string | null; template: TemplateKey; show_prices: boolean; intro: string | null;
  cover_path: string | null; partner_logo_path: string | null; partner_name: string | null;
  lead_id?: string; selection_quote_id?: string | null; primary_quote_id?: string | null;
  selection_quote_number?: string | null; primary_quote_number?: string | null; updated_at: string;
  brand: { code: string; name: string } | null; customer: string | null; city: string | null;
  by: { name: string | null; phone: string | null; title: string | null } | null;
  company: { legal_name?: string; city?: string; phone?: string | null; email?: string | null; website?: string | null } | null;
  sheets: Sheet[]; areas: DeckArea[];
  picks: { picks: Record<string, string>; name: string; note: string | null; at: string } | null;
  link?: { views: number; last_seen_at: string | null; created_at: string } | null;
  can_edit?: boolean;
}

export interface Look {
  name: string; about: string; bg: string; fg: string; muted: string; accent: string; card: string; line: string;
  heading: string; body: string; upper: boolean;
}
export const TEMPLATES: Record<TemplateKey, Look> = {
  gallery: { name: 'Gallery white', about: 'Lots of white space and big photos', bg: '#ffffff', fg: '#121316', muted: '#6b6f76', accent: '#e8452c', card: '#f5f4f1', line: '#e6e3dd',
    heading: 'var(--ms-font-loaded, Manrope), sans-serif', body: 'var(--ms-font-loaded, Manrope), sans-serif', upper: false },
  editorial: { name: 'Editorial', about: 'Magazine style with large type', bg: '#f7f3ec', fg: '#1d1a16', muted: '#7a7064', accent: '#9c4a2f', card: '#efe8dc', line: '#ddd3c3',
    heading: 'Georgia, "Times New Roman", serif', body: 'var(--ms-font-loaded, Manrope), sans-serif', upper: false },
  dark: { name: 'Dark luxe', about: 'Black with warm gold, for an evening TV meeting', bg: '#0f1012', fg: '#f4efe6', muted: '#a39b8d', accent: '#c9a46a', card: '#1b1c1f', line: '#2d2e32',
    heading: 'Georgia, "Times New Roman", serif', body: 'var(--ms-font-loaded, Manrope), sans-serif', upper: true },
  natural: { name: 'Natural', about: 'Sand and olive, for landscape and resorts', bg: '#efe9dd', fg: '#2f3326', muted: '#6f735f', accent: '#6b7a3c', card: '#e4dccb', line: '#d3c9b3',
    heading: 'var(--ms-font-loaded, Manrope), sans-serif', body: 'var(--ms-font-loaded, Manrope), sans-serif', upper: false },
  technical: { name: 'Technical', about: 'Plan first, with sizes and quantities, for builders', bg: '#f4f6f8', fg: '#14202b', muted: '#5b6875', accent: '#1f6feb', card: '#ffffff', line: '#d5dce3',
    heading: 'var(--ms-font-loaded, Manrope), sans-serif', body: 'var(--ms-font-loaded, Manrope), sans-serif', upper: true },
};

export const AREA_COLORS = ['#e8452c', '#1f6feb', '#2e9e5b', '#c9892a', '#8e44ad', '#16a2a5', '#d6336c', '#6b7a3c'];
export const SLOT_NAMES: Record<string, string> = {
  base_fabric_1: 'Base fabric', base_fabric_2: 'Base fabric 2', base_fabric_3: 'Base fabric 3', back_fabric_1: 'Back fabric', back_fabric_2: 'Back fabric 2',
  back_fabric_3: 'Back fabric 3', pillow_1: 'Pillow', pillow_2: 'Pillow 2', pillow_3: 'Pillow 3', pillow_4: 'Pillow 4', pillow_5: 'Pillow 5',
  wicker_rope_1: 'Wicker / rope', wicker_rope_2: 'Wicker / rope 2', wicker_rope_3: 'Wicker / rope 3', weaving_pattern: 'Weave pattern',
  powder_coat: 'Frame colour', wood_type: 'Wood', wood_polish: 'Wood polish', polish_type: 'Polish', stone: 'Stone', glass: 'Glass',
};
export const slotName = (k: string) => SLOT_NAMES[k] || k.replace(/_(\d)$/, ' $1').replace(/_/g, ' ').replace(/^./, (c) => c.toUpperCase());

export const optionTotal = (o: DeckOption) => o.items.reduce((s, i) => s + (Number(i.unit_mrp) || 0) * (Number(i.qty) || 0), 0);
export const optionPieces = (o: DeckOption) => o.items.reduce((s, i) => s + (Number(i.qty) || 0), 0);

export type Slide =
  | { kind: 'cover' }
  | { kind: 'about' }
  | { kind: 'plan'; sheet: Sheet }
  | { kind: 'compare'; area: DeckArea; n: number }
  | { kind: 'option'; area: DeckArea; n: number; option: DeckOption }
  | { kind: 'materials'; finishes: Finish[] }
  | { kind: 'summary' }
  | { kind: 'thanks' };

/** The slides of a deck, in order: cover, about, plans, then each area (side by side when it has several options,
 *  then one slide per option), the material board, the summary and thank you. */
export function buildSlides(d: Deck): Slide[] {
  const s: Slide[] = [{ kind: 'cover' }];
  if (d.intro) s.push({ kind: 'about' });
  for (const sh of d.sheets) if (d.areas.some((a) => a.sheet_id === sh.id)) s.push({ kind: 'plan', sheet: sh });
  d.areas.forEach((a, i) => {
    const opts = a.options.filter((o) => o.items.length);
    if (opts.length > 1) s.push({ kind: 'compare', area: a, n: i + 1 });
    for (const o of opts) s.push({ kind: 'option', area: a, n: i + 1, option: o });
  });
  const seen = new Map<string, Finish>();
  for (const a of d.areas) for (const o of a.options) for (const it of o.items) for (const f of it.finishes || []) if (!seen.has(f.id)) seen.set(f.id, f);
  if (seen.size) s.push({ kind: 'materials', finishes: Array.from(seen.values()) });
  if (d.areas.length) s.push({ kind: 'summary' });
  s.push({ kind: 'thanks' });
  return s;
}

/** Every stored file path a deck shows, grouped by where it is kept. */
export function deckPaths(d: Deck) {
  const files = [d.cover_path, d.partner_logo_path, ...d.sheets.map((s) => s.file_path), ...d.areas.map((a) => a.render_path)].filter(Boolean) as string[];
  const cat: string[] = [];
  for (const a of d.areas) for (const o of a.options) for (const it of o.items) {
    if (it.image_path) cat.push(it.image_path);
    for (const f of it.finishes || []) if (f.image_path) cat.push(f.image_path);
  }
  return { files: Array.from(new Set(files)), catalogue: Array.from(new Set(cat)) };
}

export const sizeLine = (dims: Record<string, unknown> | null | undefined) => sizeText(dims as Dims | null);
