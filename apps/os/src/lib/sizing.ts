// Size pricing: labels shared by the Costing screens.

export const SIZE_KEYS = ['l', 'w', 'h', 'sh', 'bh', 'dia'] as const;
export const SIZE_SHORT: Record<string, string> = { l: 'L', w: 'D', h: 'H', sh: 'SH', bh: 'BH', dia: 'Dia' };

export const GROWS: { code: string; label: string; hint: string }[] = [
  { code: 'none', label: 'Does not change', hint: 'Hardware, accessories, fixed charges' },
  { code: 'lwh', label: 'All sides (L + D + H)', hint: 'Frame tubes, coating, fabrication labour' },
  { code: 'lw', label: 'Length + depth', hint: 'A base frame or a rim' },
  { code: 'l', label: 'Length', hint: 'Things that run along the length only' },
  { code: 'w', label: 'Depth', hint: 'Things that run along the depth only' },
  { code: 'h', label: 'Height', hint: 'Legs, swing chains, stands' },
  { code: 'area_lw', label: 'Seat / top area (L × D)', hint: 'Fabric, cushion, weaving, glass or stone top' },
  { code: 'area_lh', label: 'Back area (L × H)', hint: 'A woven or upholstered back' },
];

export function sizeLine(d: Record<string, number | string> | null | undefined) {
  if (!d) return '';
  const parts = SIZE_KEYS.filter((k) => Number(d[k]) > 0).map((k) => `${SIZE_SHORT[k]} ${d[k]}`);
  return parts.length ? `${parts.join(' × ')} mm` : '';
}
