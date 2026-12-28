// Frame weight from sections: worked out here, never by the AI. kg = cross-section (mm²) × length (mm) × count × density.
export type Shape = 'square' | 'rect' | 'round' | 'flat' | 'angle' | 'channel' | 'rod' | 'sheet';
export type Metal = 'al' | 'ms' | 'ss';
export const SHAPES: { code: Shape; label: string; hint: string }[] = [
  { code: 'square', label: 'Square tube', hint: '25x1.5' }, { code: 'rect', label: 'Rect. tube', hint: '40x20x1.5' },
  { code: 'round', label: 'Round tube', hint: '25.4x1.6' }, { code: 'flat', label: 'Flat bar', hint: '40x5' },
  { code: 'angle', label: 'Angle', hint: '25x25x3' }, { code: 'channel', label: 'Channel', hint: '50x25x3' },
  { code: 'rod', label: 'Round bar', hint: '12' }, { code: 'sheet', label: 'Sheet / plate', hint: '300x2' },
];
export const METALS: { code: Metal; label: string; density: number }[] = [
  { code: 'al', label: 'Aluminium', density: 2.70 }, { code: 'ms', label: 'Mild steel (MS)', density: 7.85 }, { code: 'ss', label: 'Stainless steel (SS)', density: 7.93 },
];

export function sizeNums(size: string): number[] {
  return (size.match(/\d+(?:\.\d+)?/g) || []).map(Number).filter((n) => n > 0);
}

/** Cross-section in mm² for a shape and its size text ("25x25x1.5"); null when the size does not fit the shape. */
export function area(shape: Shape, size: string): number | null {
  const n = sizeNums(size);
  if (shape === 'rod') return n.length >= 1 ? (Math.PI / 4) * n[0] ** 2 : null;
  if (n.length < 2) return null;
  const t = n[n.length - 1], a = n[0], b = n.length >= 3 ? n[1] : a;
  switch (shape) {
    case 'square': case 'rect': return 2 * t >= Math.min(a, b) ? a * b : a * b - (a - 2 * t) * (b - 2 * t);
    case 'round': return 2 * t >= a ? (Math.PI / 4) * a * a : (Math.PI / 4) * (a * a - (a - 2 * t) ** 2);
    case 'flat': case 'sheet': return a * t;
    case 'angle': return t * (a + b - t);
    case 'channel': return t * (a + 2 * b - 2 * t);
  }
  return null;
}

export function memberKg(m: { material: Metal; shape: Shape; size: string; length_mm: number; count: number }): number | null {
  const ar = area(m.shape, m.size);
  const d = METALS.find((x) => x.code === m.material)?.density;
  if (ar == null || !d || !(m.length_mm > 0) || !(m.count > 0)) return null;
  return (ar * m.length_mm * m.count * d) / 1e6;
}
