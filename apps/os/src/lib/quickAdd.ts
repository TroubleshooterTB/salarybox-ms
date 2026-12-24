// Quick add on the quote: "oki 2 950x750" → search "oki", 2 pieces, size L 950 × D 750 (mm).
// Also understands "x2" / "2 pcs" / "qty 2", "950 x 750 x 300", sizes in cm ("95x75cm") and "dia 600".
export interface Quick { words: string; qty: number | null; dims: Record<string, number> }

export function parseQuick(input: string): Quick {
  let s = ` ${input.toLowerCase()} `;
  const dims: Record<string, number> = {};
  let qty: number | null = null;
  // sizes like 950x750 or 950 × 750 × 300, optional cm/mm after
  s = s.replace(/(\d+(?:\.\d+)?)\s*[x×*]\s*(\d+(?:\.\d+)?)(?:\s*[x×*]\s*(\d+(?:\.\d+)?))?\s*(cm|mm)?(?=\s)/, (_m, a, b, c, unit) => {
    const f = unit === 'cm' ? 10 : 1;
    dims.l = Math.round(Number(a) * f); dims.w = Math.round(Number(b) * f);
    if (c) dims.h = Math.round(Number(c) * f);
    return ' ';
  });
  s = s.replace(/\s(?:dia|d|ø)\s*(\d+(?:\.\d+)?)\s*(cm|mm)?(?=\s)/, (_m, a, unit) => { dims.dia = Math.round(Number(a) * (unit === 'cm' ? 10 : 1)); return ' '; });
  // quantity: x2, 2x, 2 pcs, 2 nos, qty 2, or a lone small number
  s = s.replace(/\s(?:x|qty\s*)(\d{1,3})(?=\s)|\s(\d{1,3})\s*(?:x|pcs?|nos?|pieces?|units?)(?=\s)/, (_m, a, b) => { qty = Number(a || b); return ' '; });
  if (qty === null) s = s.replace(/^(.*\s)(\d{1,3})(?=\s)/, (_m, pre, a) => { qty = Number(a); return pre; });
  return { words: s.replace(/\s+/g, ' ').trim(), qty, dims };
}

export const quickText = (q: Quick) => {
  const parts: string[] = [];
  if (q.qty) parts.push(`× ${q.qty}`);
  if (q.dims.l && q.dims.w) parts.push(`L ${q.dims.l} × D ${q.dims.w}${q.dims.h ? ` × H ${q.dims.h}` : ''} mm`);
  if (q.dims.dia) parts.push(`Ø ${q.dims.dia} mm`);
  return parts.join(' · ');
};
