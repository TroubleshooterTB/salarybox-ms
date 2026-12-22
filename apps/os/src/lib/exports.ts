// Export orders: the buyer abroad, currency and exchange rate, delivery terms, and the documents made from them.

export const INCOTERM: Record<string, string> = {
  EXW: 'EXW · buyer collects from our factory',
  FCA: 'FCA · we hand over to the buyer’s carrier',
  FOB: 'FOB · we load it on the ship at the Indian port',
  CFR: 'CFR · we pay sea freight to their port',
  CIF: 'CIF · we pay sea freight and insurance to their port',
  CPT: 'CPT · we pay freight to their place',
  CIP: 'CIP · we pay freight and insurance to their place',
  DAP: 'DAP · we deliver to their door, they pay import duty',
  DDP: 'DDP · we deliver to their door and pay import duty',
};
export const PAYS_FREIGHT = ['CFR', 'CIF', 'CPT', 'CIP', 'DAP', 'DDP'];
export const SHIP_BY: Record<string, string> = { sea: 'Sea', air: 'Air', courier: 'Courier', road: 'Road' };

export interface ExportDetails {
  order_id: string; buyer_name: string; buyer_address: string | null; buyer_country: string; buyer_tax_id: string | null;
  buyer_ref: string | null; consignee: string | null; notify_party: string | null; currency: string; fx_rate: number | null;
  incoterm: string; mode: string; port_of_loading: string | null; port_of_discharge: string | null; final_destination: string | null;
  lut: boolean; freight: number; insurance: number; payment_terms: string | null; marks: string | null;
  proforma_number: string | null; proforma_date: string | null; proforma_revision: number; proforma_total: number | null;
  container_no: string | null; seal_no: string | null; vessel: string | null; shipping_bill_no: string | null;
  shipping_bill_date: string | null; shipping_bill_port: string | null; bl_no: string | null; bl_date: string | null; shipped_on: string | null;
}
export interface ExportLine {
  order_line_id: string; sort: number; name: string; description: string | null; hsn: string; qty: number;
  unit_price: number | null; amount: number; inr_before_gst: number;
}
export interface ExportProfile { iec?: string; lut_arn?: string; lut_valid_till?: string; ad_code?: string; swift?: string; port_of_loading?: string }
export interface ExportView {
  order: { id: string; number: string | null; status: string; segment: string | null; brand_code: string | null; contact_name: string | null;
    salesperson_name: string | null; amount_total: number | null; paid: number | null; balance: number | null };
  details: ExportDetails | null;
  lines: ExportLine[];
  invoice: { id: string; number: string | null; status: string; invoice_date: string | null; currency: string | null; fx_rate: number | null;
    foreign_total: number | null; total: number | null; lut: boolean | null } | null;
  boxes: number;
  profile: ExportProfile | null;
  currencies: string[];
  can: { edit: boolean; ship: boolean; accounts: boolean; money: boolean; locked: boolean };
}
export interface PackingBox { id: string; seq: number; code: string; label: string; l_cm: number | null; w_cm: number | null; h_cm: number | null; kg: number | null; net_kg: number | null; cbm: number }
export interface Packing { boxes: PackingBox[]; totals: { boxes: number; gross_kg: number; net_kg: number; net_missing: number; size_missing: number; cbm: number } }

export interface ExportRow {
  order_id: string; order_number: string | null; order_status: string; brand_code: string | null; salesperson_name: string | null;
  buyer_name: string; buyer_country: string; currency: string; incoterm: string; mode: string; lut: boolean; port_of_discharge: string | null;
  proforma_number: string | null; proforma_date: string | null; proforma_total: number | null; invoice_id: string | null;
  invoice_number: string | null; invoice_date: string | null; invoice_status: string | null; invoice_foreign_total: number | null;
  invoice_total: number | null; shipping_bill_no: string | null; shipping_bill_date: string | null; bl_no: string | null;
  container_no: string | null; shipped_on: string | null; balance: number | null; next_step: string; sb_late: boolean | null; updated_at: string;
}

export const NEXT_TONE: Record<string, 'neutral' | 'ok' | 'warn' | 'bad' | 'accent'> = {
  'Send the proforma': 'accent', 'Being made': 'neutral', 'Raise the export invoice': 'accent', 'Record the shipping bill': 'warn',
  'Record the bill of lading': 'warn', 'Waiting for payment': 'warn', Done: 'ok', Cancelled: 'bad',
};

export const fx = (n: number | null | undefined, cur: string) =>
  `${cur} ${Number(n || 0).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`;

const CUR_NAME: Record<string, [string, string]> = {
  USD: ['US Dollars', 'Cents'], EUR: ['Euros', 'Cents'], GBP: ['Pounds Sterling', 'Pence'], AED: ['UAE Dirhams', 'Fils'],
  AUD: ['Australian Dollars', 'Cents'], SGD: ['Singapore Dollars', 'Cents'],
};
const ONES = ['', 'One', 'Two', 'Three', 'Four', 'Five', 'Six', 'Seven', 'Eight', 'Nine', 'Ten', 'Eleven', 'Twelve', 'Thirteen',
  'Fourteen', 'Fifteen', 'Sixteen', 'Seventeen', 'Eighteen', 'Nineteen'];
const TENS = ['', '', 'Twenty', 'Thirty', 'Forty', 'Fifty', 'Sixty', 'Seventy', 'Eighty', 'Ninety'];
const two = (n: number) => (n < 20 ? ONES[n] : `${TENS[Math.floor(n / 10)]}${n % 10 ? ' ' + ONES[n % 10] : ''}`);
const three = (n: number) => `${n >= 100 ? ONES[Math.floor(n / 100)] + ' Hundred' + (n % 100 ? ' ' : '') : ''}${n % 100 ? two(n % 100) : ''}`;
function words(n: number) {
  if (n === 0) return 'Zero';
  const parts: string[] = [];
  for (const [size, name] of [[1e9, 'Billion'], [1e6, 'Million'], [1e3, 'Thousand']] as [number, string][]) {
    if (n >= size) { parts.push(`${three(Math.floor(n / size))} ${name}`); n %= size; }
  }
  if (n) parts.push(three(n));
  return parts.join(' ');
}
// "US Dollars Two Thousand Nine Hundred and Cents Fifty Only"
export function amountInWords(amount: number, cur: string) {
  const [main, sub] = CUR_NAME[cur] || [cur, 'Cents'];
  const whole = Math.floor(Math.abs(amount));
  const cents = Math.round((Math.abs(amount) - whole) * 100);
  return `${main} ${words(whole)}${cents ? ` and ${sub} ${two(cents)}` : ''} Only`;
}
