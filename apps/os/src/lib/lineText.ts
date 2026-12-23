// Order and quote line descriptions (typed in Odoo or built from the catalogue) split into what people read:
//   "[Minimal Stroke] Breeza Sofa - Single Seater\nWicker -Rehau Germany wicker\nL- 2100 W - 780 mm"
//   → brand "Minimal Stroke", name "Breeza Sofa - Single Seater", specs [{Wicker, Rehau Germany wicker}], size "L 2100 × W 780 mm".

export interface LineText { brand: string | null; name: string; specs: { label: string; value: string }[]; size: string | null; notes: string[] }

const LABELS = 'Aluminium|Aluminum|Base Frame|Frame|MS Frame|SS Frame|Powder ?Coating|Powdercoating|Paint|Wicker|Rope|Fabric|Foam|Cushion|Wood|Woodlog|Polish|Stone|Glass|Top|Bush|Hanging(?: Mechanism)?|Mechanism|Chain|Hardware|Finish|Leg|Legs|Base|Weaving(?: Pattern)?|Pattern|Dimensions|Size';
const SPEC = new RegExp(`^(${LABELS})\\s*[\\-:\\u2013]\\s*(.+)$`, 'i');
const INLINE = new RegExp(`\\s(?=(?:${LABELS})\\s*[\\-:\\u2013]\\s)`, 'gi');
const SIZE = /^(?:dimensions?\s*[-:]\s*)?(?:L\s*[-:]?\s*\d|W\s*[-:]?\s*\d|H\s*[-:]?\s*\d|Dia\b|\d+\s*[x×*]\s*\d+)/i;

const tidySize = (s: string) => s.replace(/^dimensions?\s*[-:]\s*/i, '')
  .replace(/\b(L|W|H|D|SH|BH|Dia)\s*[-:]\s*/gi, (_, k: string) => `${k.toUpperCase() === 'DIA' ? 'Dia' : k.toUpperCase()} `)
  .replace(/\s*\*\s*/g, ' × ').replace(/\s+/g, ' ').trim()
  .replace(/(\d)\s+(?=(L|W|H|D|SH|BH|Dia)\s\d)/g, '$1 × ');

export function lineText(description: string | null | undefined, fallbackName?: string | null): LineText {
  const raw = (description || fallbackName || '').replace(/\r/g, '');
  let lines = raw.split('\n').map((l) => l.trim()).filter(Boolean);
  if (!lines.length) return { brand: null, name: fallbackName || 'Item', specs: [], size: null, notes: [] };
  // one long line typed with everything: break it at each material label
  if (lines.length === 1 && lines[0].length > 80) lines = lines[0].split(INLINE).map((x) => x.trim()).filter(Boolean);
  let first = lines.shift()!;
  let brand: string | null = null;
  const b = first.match(/^\[([^\]]+)\]\s*/);
  if (b) { brand = b[1].replace(/Urabn/i, 'Urban').trim(); first = first.slice(b[0].length).trim(); }
  const specs: LineText['specs'] = []; const notes: string[] = []; let size: string | null = null;
  for (const l of lines) {
    // a trailing size on the last material line ("… Mechanism. L- 1995 W - 690 mm")
    const tail = l.match(/\s(L\s*[-:]\s*\d.*)$/i);
    const body = tail ? l.slice(0, tail.index).trim() : l;
    if (tail && !size) size = tidySize(tail[1]);
    if (!body) continue;
    if (SIZE.test(body)) { size ||= tidySize(body); continue; }
    const m = body.match(SPEC);
    if (m && !/^dimensions|^size/i.test(m[1])) specs.push({ label: m[1].replace(/coating/i, 'coating').replace(/^powdercoating$/i, 'Powder coating'), value: m[2].replace(/^[-\s]+/, '').trim() });
    else if (m) size ||= tidySize(m[2]);
    else if (/^-\s/.test(body) && specs.length) specs[specs.length - 1].value += ` · ${body.replace(/^-\s*/, '')}`;
    else notes.push(body.replace(/^note\s*[-:]\s*/i, 'Note: '));
  }
  return { brand, name: first.replace(/\s+/g, ' '), specs, size, notes };
}
