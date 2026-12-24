// Report builder: the lists people may build reports from. Each reads an existing list view with the person's own
// sign-in, so rows, masked phones and hidden rates follow the same rules as the workspace screens. Phone numbers are
// left out of the builder altogether.
import type { Action } from '@/lib/os';

export type FieldType = 'text' | 'num' | 'money' | 'date' | 'bool';
export interface Field { key: string; label: string; type: FieldType }
export interface Dataset {
  key: string; label: string; view: string; module: string; action?: Action; date: string; fields: Field[]; defaultCols: string[];
}

const t = (key: string, label: string): Field => ({ key, label, type: 'text' });
const m = (key: string, label: string): Field => ({ key, label, type: 'money' });
const n = (key: string, label: string): Field => ({ key, label, type: 'num' });
const d = (key: string, label: string): Field => ({ key, label, type: 'date' });
const b = (key: string, label: string): Field => ({ key, label, type: 'bool' });

export const DATASETS: Dataset[] = [
  { key: 'leads', label: 'Enquiries', view: 'sales_lead_list', module: 'sales.leads', date: 'created_at',
    fields: [t('title', 'Enquiry'), t('contact_name', 'Customer'), t('owner_name', 'Salesperson'), t('stage_code', 'Stage'), t('segment_code', 'Segment'),
      t('source_code', 'Source'), t('temperature', 'Hot / warm / cold'), t('brand_code', 'Brand'), t('city', 'City'), t('architect_name', 'Architect / designer'),
      t('lost_reason_code', 'Lost reason'), m('expected_value', 'Expected value'), m('weighted_value', 'Weighted value'), n('confidence_pct', 'Confidence %'),
      d('created_at', 'Received on'), d('deadline', 'Expected closing'), d('next_followup_at', 'Next follow-up'), d('closed_at', 'Closed on')],
    defaultCols: ['title', 'contact_name', 'owner_name', 'stage_code', 'expected_value', 'created_at'] },
  { key: 'quotes', label: 'Quotations', view: 'sales_quote_list', module: 'sales.quotes', date: 'quote_date',
    fields: [t('number', 'Quote no.'), t('contact_name', 'Customer'), t('salesperson_name', 'Salesperson'), t('state', 'Status'), t('quote_type', 'Quote type'),
      t('brand_code', 'Brand'), t('segment_code', 'Segment'), t('city', 'City'), t('approval_status', 'Approval'), m('total_mrp', 'Value at MRP'),
      n('discount_pct', 'Discount %'), m('amount_total', 'Quote value'), d('quote_date', 'Quote date'), d('valid_until', 'Valid until'), t('order_ref', 'Order')],
    defaultCols: ['number', 'contact_name', 'salesperson_name', 'state', 'amount_total', 'quote_date'] },
  { key: 'orders', label: 'Orders', view: 'sales_order_list', module: 'sales.orders', date: 'order_date',
    fields: [t('number', 'Order no.'), t('contact_name', 'Customer'), t('salesperson_name', 'Salesperson'), t('status', 'Status'), t('brand_code', 'Brand'),
      t('segment_code', 'Segment'), t('site_city', 'Site city'), m('amount_total', 'Order value'), m('paid_verified', 'Received'), m('balance_due', 'Balance'),
      n('advance_pct', 'Advance %'), d('order_date', 'Order date'), d('released_at', 'Released on'), t('design_status', 'Design'), b('installation_needed', 'Installation')],
    defaultCols: ['number', 'contact_name', 'salesperson_name', 'status', 'amount_total', 'balance_due', 'order_date'] },
  { key: 'payments', label: 'Payments received', view: 'sales_order_payment_list', module: 'sales.orders', date: 'received_on',
    fields: [t('voucher_number', 'Receipt no.'), t('order_number', 'Order'), t('contact_name', 'Customer'), t('salesperson_name', 'Salesperson'), t('mode', 'Mode'),
      t('kind', 'Kind'), t('status', 'Status'), m('amount', 'Amount'), d('received_on', 'Received on'), t('recorded_by_name', 'Recorded by')],
    defaultCols: ['voucher_number', 'order_number', 'contact_name', 'mode', 'status', 'amount', 'received_on'] },
  { key: 'invoices', label: 'Invoices', view: 'invoice_list', module: 'accounts', date: 'invoice_date',
    fields: [t('number', 'Invoice no.'), t('kind', 'Kind'), t('status', 'Status'), t('order_number', 'Order'), t('bill_to_name', 'Billed to'), t('salesperson_name', 'Salesperson'),
      t('brand_code', 'Brand'), m('taxable', 'Before GST'), m('cgst', 'CGST'), m('sgst', 'SGST'), m('igst', 'IGST'), m('total', 'Total'), m('balance_payable', 'Balance'),
      d('invoice_date', 'Invoice date'), b('inter_state', 'Outside Maharashtra')],
    defaultCols: ['number', 'bill_to_name', 'status', 'taxable', 'total', 'invoice_date'] },
  { key: 'purchase_orders', label: 'Purchase orders', view: 'purchase_order_list', module: 'purchase', date: 'order_date',
    fields: [t('number', 'PO no.'), t('vendor_name', 'Vendor'), t('status', 'Status'), t('plant_code', 'Plant'), m('subtotal', 'Before GST'), m('total', 'Total'),
      d('order_date', 'PO date'), d('due_date', 'Due'), b('late', 'Late'), t('created_by_name', 'Made by'), n('line_count', 'Lines')],
    defaultCols: ['number', 'vendor_name', 'status', 'total', 'order_date', 'due_date'] },
  { key: 'stock', label: 'Stock in hand', view: 'stock_on_hand', module: 'inventory', date: 'received_on',
    fields: [t('item_code', 'Item code'), t('item_name', 'Item'), t('unit', 'Unit'), t('shade_name', 'Shade'), t('lot_no', 'Batch'), t('location_name', 'Place'),
      t('location_kind', 'Kind of place'), n('qty', 'Quantity'), n('reserved', 'Kept aside'), d('received_on', 'Received on')],
    defaultCols: ['item_name', 'shade_name', 'location_name', 'qty', 'reserved'] },
  { key: 'job_cards', label: 'Job cards', view: 'job_card_list', module: 'production', date: 'created_at',
    fields: [t('number', 'Job card'), t('order_number', 'Order'), t('work_centre_name', 'Work centre'), t('plant_code', 'Plant'), t('status', 'Status'), t('assigned_name', 'Assigned to'),
      n('qty', 'Pieces'), n('done_qty', 'Done'), n('failed_qty', 'Failed check'), n('minutes_total', 'Minutes'), d('due_date', 'Due'), b('late', 'Late'),
      d('created_at', 'Made on'), d('finished_at', 'Finished on')],
    defaultCols: ['number', 'order_number', 'work_centre_name', 'status', 'qty', 'done_qty', 'due_date'] },
  { key: 'service', label: 'After-sales tickets', view: 'service_ticket_list', module: 'service', date: 'created_at',
    fields: [t('number', 'Ticket'), t('title', 'Problem'), t('contact_name', 'Customer'), t('site_city', 'City'), t('brand_code', 'Brand'), t('kind', 'Kind'), t('source', 'Came from'),
      t('priority', 'Priority'), t('owner_name', 'Owner'), t('status', 'Status'), b('in_warranty', 'In warranty'), t('cover', 'Cover'), m('charge_total', 'Charge'),
      b('late', 'Late'), d('created_at', 'Opened on'), d('resolved_at', 'Resolved on')],
    defaultCols: ['number', 'title', 'contact_name', 'status', 'owner_name', 'created_at'] },
  { key: 'installations', label: 'Installations', view: 'installation_list', module: 'installation', date: 'scheduled_on',
    fields: [t('order_number', 'Order'), t('contact_name', 'Customer'), t('site_city', 'City'), t('salesperson_name', 'Salesperson'), t('status', 'Status'), t('team_name', 'Team'),
      t('team_kind', 'Own team / contractor'), d('scheduled_on', 'Planned for'), d('promised_date', 'Promised'), d('done_at', 'Done on'), n('open_issues', 'Open problems')],
    defaultCols: ['order_number', 'contact_name', 'site_city', 'status', 'team_name', 'scheduled_on'] },
  { key: 'vendor_bills', label: 'Vendor bills', view: 'vendor_bill_list', module: 'accounts', date: 'bill_date',
    fields: [t('number', 'Bill'), t('vendor_name', 'Vendor'), t('kind', 'Kind'), t('status', 'Status'), t('vendor_bill_no', "Vendor's bill no."), m('taxable', 'Before GST'),
      m('total', 'Total'), m('tds_amount', 'TDS'), m('left_to_pay', 'Left to pay'), b('is_msme', 'MSME'), b('overdue', 'Overdue'), d('bill_date', 'Bill date'), d('due_date', 'Due')],
    defaultCols: ['number', 'vendor_name', 'status', 'total', 'left_to_pay', 'due_date'] },
];

export type Op = 'is' | 'not' | 'contains' | 'gte' | 'lte' | 'yes' | 'no' | 'empty' | 'filled';
export const OPS: Record<FieldType, [Op, string][]> = {
  text: [['is', 'is'], ['not', 'is not'], ['contains', 'contains'], ['empty', 'is empty'], ['filled', 'is filled']],
  num: [['gte', 'at least'], ['lte', 'at most'], ['is', 'equals'], ['empty', 'is empty']],
  money: [['gte', 'at least'], ['lte', 'at most'], ['empty', 'is empty']],
  date: [['gte', 'on or after'], ['lte', 'on or before'], ['empty', 'is empty'], ['filled', 'is filled']],
  bool: [['yes', 'yes'], ['no', 'no']],
};

export interface Filter { field: string; op: Op; value?: string }
export interface ReportConfig {
  cols: string[]; from?: string; to?: string; filters: Filter[];
  group?: string; groupMonth?: boolean; measure: 'count' | string; sort?: 'value' | 'label'; chart: 'bar' | 'none';
}
export const emptyConfig = (ds: Dataset): ReportConfig => ({ cols: ds.defaultCols, filters: [], measure: 'count', chart: 'bar', sort: 'value' });

// PostgREST filter on a query builder (kept loose: the builder's exact type changes per view).
// eslint-disable-next-line @typescript-eslint/no-explicit-any
export function applyFilter(q: any, f: Filter, type: FieldType) {
  const v = (f.value || '').trim();
  switch (f.op) {
    case 'is': return v ? q.eq(f.field, v) : q;
    case 'not': return v ? q.neq(f.field, v) : q;
    case 'contains': return v ? q.ilike(f.field, `%${v.replace(/[%_,()]/g, ' ')}%`) : q;
    case 'gte': return v ? q.gte(f.field, type === 'date' ? v : Number(v)) : q;
    case 'lte': return v ? q.lte(f.field, type === 'date' ? `${v}T23:59:59` : Number(v)) : q;
    case 'yes': return q.eq(f.field, true);
    case 'no': return q.eq(f.field, false);
    case 'empty': return q.is(f.field, null);
    case 'filled': return q.not(f.field, 'is', null);
  }
  return q;
}

export function cellText(v: unknown, type: FieldType): string {
  if (v === null || v === undefined || v === '') return '—';
  if (type === 'money') return '₹' + Number(v).toLocaleString('en-IN', { maximumFractionDigits: 0 });
  if (type === 'num') return Number(v).toLocaleString('en-IN', { maximumFractionDigits: 2 });
  if (type === 'bool') return v ? 'Yes' : 'No';
  if (type === 'date') { const s = String(v); const dt = new Date(s.length === 10 ? s + 'T00:00:00' : s); return isNaN(+dt) ? s : dt.toLocaleDateString('en-IN', { day: 'numeric', month: 'short', year: 'numeric' }); }
  return String(v).replaceAll('_', ' ');
}

export function toCsv(rows: Record<string, unknown>[], fields: Field[]): string {
  const esc = (s0: string) => { const s = /^[=+\-@\t]/.test(s0) ? "'" + s0 : s0; return /[",\n]/.test(s) ? `"${s.replaceAll('"', '""')}"` : s; };
  const lines = [fields.map((f) => esc(f.label)).join(',')];
  for (const r of rows) lines.push(fields.map((f) => { const v = r[f.key]; return esc(v === null || v === undefined ? '' : String(v)); }).join(','));
  return '\ufeff' + lines.join('\n');
}

export const ROW_LIMIT = 5000;
