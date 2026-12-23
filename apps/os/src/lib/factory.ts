// Manufacturing orders (MO): the factory's order for each released customer order, sometimes in parts.
export interface MoRow {
  id: string; number: string | null; legacy_number: string | null; part_no: number; status: 'open' | 'done' | 'cancelled';
  deliver_by: string | null; notes: string | null; order_id: string; order_number: string | null; order_legacy_number: string | null;
  order_status: string; segment_code: string | null; customer_name: string | null; brand_code: string | null;
  promised_date: string | null; forecast_date: string | null;
  queries_cleared_at: string | null; queries_cleared_by_name: string | null; queries_note: string | null;
  materials_checked_at: string | null; materials_checked_by_name: string | null; materials_note: string | null;
  created_at: string; line_count: number; pieces: number; cards: number; cards_done: number;
  job_work_orders: number; purchase_orders: number; can_edit: boolean;
  client_name: string | null; site_location: string | null; received_on: string | null; material_ready_by: string | null;
  stage_note: string | null; source: string | null; tracker_items: number; tracker_pieces: number; tracker_ready: number;
  work_status?: WorkStatus | null; work_status_note?: string | null; vendor_orders?: { kind: string; ref: string }[] | null;
  sheet_synced_at?: string | null;
}
export type WorkStatus = 'in_work' | 'material_ready' | 'waiting_selection' | 'on_hold' | 'po_pending' | 'delivered' | 'cancelled';
// The factory's own status for an MO (from the Factory Work Update sheet)
export const WORK_STATUS: Record<WorkStatus, string> = {
  in_work: 'Being made', material_ready: 'Ready for delivery', waiting_selection: 'Waiting for customer selection',
  on_hold: 'On hold', po_pending: 'Factory PO to make', delivered: 'Delivered', cancelled: 'Cancelled',
};
export const WORK_TONE: Record<WorkStatus, 'neutral' | 'ok' | 'warn' | 'bad' | 'accent'> = {
  in_work: 'accent', material_ready: 'ok', waiting_selection: 'warn', on_hold: 'bad', po_pending: 'warn', delivered: 'ok', cancelled: 'neutral',
};
export interface ItemOutside {
  cushion_maker?: string; fabric?: string; cushion?: string; glass?: string; glass_type?: string; stone?: string; stone_type?: string;
  polish?: string; rope?: string; remark?: string;
}
export interface MoItem { id: string; mo_id: string; sort: number; item_name: string; qty: number | null; note: string | null; steps: Record<string, string>; outside?: ItemOutside | null }
// The making steps of the factory's own tracker (Factory Work Update), in the order the factory follows.
export const TRACKER_STEPS: [string, string][] = [
  ['po_queries', 'Questions cleared'], ['material_list', 'Material list'], ['work_started', 'Work started'], ['sub_po', 'Vendor orders'],
  ['fabrication', 'Fabrication'], ['powder_coating', 'Powder coating'], ['weight_record', 'Weight'], ['weaving', 'Weaving'],
  ['wood_work', 'Wood work'], ['wood_polish', 'Wood polish'], ['stone', 'Stone'], ['rope_making', 'Rope making'],
  ['cushion_farma', 'Cushion farma'], ['fitting', 'Fitting'], ['cushion', 'Cushion'], ['glass', 'Glass'], ['final_qc', 'Final check'], ['ready', 'Ready'],
];
export interface MoLine {
  mo_id: string; mo_number: string; order_line_id: string; sort: number; description: string | null; qty: number;
  dims: Record<string, string | number | null>; placement: string | null; customisation_note: string | null;
  product_name: string | null; product_code: string | null; image_path: string | null;
  cards: number; cards_done: number; cards_started: number;
}
export interface MoMaterial {
  mo_id: string; order_line_id: string; set_id: string; set_qty: number; slot_key: string;
  finish_name: string | null; finish_code: string | null; family_name: string | null; image_path: string | null;
}
export const MO_STATUS: Record<string, string> = { open: 'In the factory', done: 'Done', cancelled: 'Cancelled' };
export const MO_TONE: Record<string, 'accent' | 'ok' | 'bad'> = { open: 'accent', done: 'ok', cancelled: 'bad' };

/** "Part 2" only when an order has more than one MO. */
export const moOrderText = (m: Pick<MoRow, 'order_number' | 'order_legacy_number' | 'client_name' | 'customer_name'>) =>
  m.order_number || m.order_legacy_number ? `For order ${m.order_number || m.order_legacy_number}` : 'No order in the system';

export const moTitle = (m: Pick<MoRow, 'number' | 'legacy_number' | 'part_no'>) =>
  (m.number || m.legacy_number || 'MO') + (m.part_no > 1 ? ` · Part ${m.part_no}` : '');

export function dimsText(d: Record<string, string | number | null> | null | undefined) {
  if (!d) return '';
  const map: [string, string][] = [['l', 'L'], ['w', 'W'], ['d', 'D'], ['h', 'H'], ['sh', 'SH'], ['bh', 'BH'], ['dia', 'Dia']];
  const known = map.filter(([k]) => d[k] != null && d[k] !== '').map(([k, label]) => `${label} ${d[k]}`);
  if (known.length) return known.join(' × ');
  return Object.entries(d).filter(([, v]) => v != null && v !== '').map(([k, v]) => `${k} ${v}`).join(' × ');
}

export const slotName = (k: string) => k.replace(/_(\d+)$/, ' $1').replace(/_/g, ' ').replace(/^./, (c) => c.toUpperCase());

export const plural = (n: number, one: string, many = one + 's') => `${n} ${Number(n) === 1 ? one : many}`;

const STEP_INDEX = new Map(TRACKER_STEPS.map(([k], i) => [k, i]));
const stepName = (k: string) => TRACKER_STEPS.find(([x]) => x === k)?.[1] || k.replace(/_/g, ' ');

/** Where an MO stands, worked out from its items' step ticks: what is moving, what is stuck, how far the slowest item got. */
export function moProgress(items: MoItem[]) {
  const total = items.length;
  const ready = items.filter((i) => i.steps?.ready === 'done').length;
  const moving = new Map<string, number>();
  const held = new Map<string, number>();
  let slowest: { name: string; step: string | null; at: number } | null = null;
  for (const it of items) {
    let last = -1;
    for (const [k, v] of Object.entries(it.steps || {})) {
      const i = STEP_INDEX.get(k) ?? -1;
      if (v === 'done' && i > last) last = i;
      if (v === 'in_progress') moving.set(k, (moving.get(k) || 0) + 1);
      if (v === 'hold' || v === 'pending') held.set(k, (held.get(k) || 0) + 1);
    }
    if (it.steps?.ready === 'done') continue;
    if (!slowest || last < slowest.at) slowest = { name: it.item_name, step: last >= 0 ? TRACKER_STEPS[last][0] : null, at: last };
  }
  const list = (m: Map<string, number>) => [...m.entries()].sort((a, b) => (STEP_INDEX.get(a[0]) ?? 0) - (STEP_INDEX.get(b[0]) ?? 0))
    .map(([k, n]) => ({ key: k, name: stepName(k), n }));
  // step-by-step: of the items that use a step, how many have it done
  const perStep = TRACKER_STEPS.map(([k, label]) => {
    const using = items.filter((i) => i.steps?.[k] != null && i.steps[k] !== 'na');
    return { key: k, label, used: using.length, done: using.filter((i) => i.steps[k] === 'done').length };
  }).filter((x) => x.used > 0);
  return {
    total, ready, moving: list(moving), held: list(held), perStep,
    slowest: slowest ? { name: slowest.name, lastDone: slowest.step ? stepName(slowest.step) : null } : null,
  };
}
