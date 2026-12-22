// Accounts: vendor bills, payments, notes, cash closing, Tally export. Shared types and plain-word labels.

export type BillKind = 'purchase' | 'job_work' | 'contractor' | 'other';
export type BillStatus = 'draft' | 'to_approve' | 'approved' | 'part_paid' | 'paid' | 'cancelled';
type Tone = 'neutral' | 'ok' | 'warn' | 'bad' | 'accent';

export const BILL_KIND: Record<BillKind, string> = {
  purchase: 'Goods bought', job_work: 'Outside work', contractor: 'Installation contractor', other: 'Other (freight, services)',
};
export const BILL_STATUS: Record<BillStatus, { label: string; tone: Tone }> = {
  draft: { label: 'Being entered', tone: 'neutral' },
  to_approve: { label: 'Waiting for approval', tone: 'warn' },
  approved: { label: 'To pay', tone: 'accent' },
  part_paid: { label: 'Part paid', tone: 'accent' },
  paid: { label: 'Paid', tone: 'ok' },
  cancelled: { label: 'Cancelled', tone: 'neutral' },
};

export interface Bill {
  id: string; number: string | null; vendor_id: string; vendor_name: string; vendor_gstin: string | null; kind: BillKind; status: BillStatus;
  vendor_bill_no: string | null; bill_date: string | null; due_date: string | null; inter_state: boolean;
  taxable: number; cgst: number; sgst: number; igst: number; round_off: number; total: number;
  tds_section: string | null; tds_rate: number; tds_amount: number; payable: number; paid: number; debited: number; left_to_pay: number;
  is_msme: boolean; flags: string[]; note: string | null; submitted_by_name: string | null; submitted_at: string | null;
  approved_by_name: string | null; approved_at: string | null; approval_note: string | null; cancel_reason: string | null; created_at: string;
  overdue: boolean; in_tally: boolean; can_edit: boolean; can_approve: boolean;
}
export interface BillLine {
  id: string; bill_id: string; sort: number; po_line_id: string | null; jw_line_id: string | null; installation_id: string | null;
  order_id: string | null; order_number: string | null; description: string; hsn: string | null; qty: number; unit: string; rate: number;
  ref_rate: number | null; taxable: number; gst_rate: number; cgst: number; sgst: number; igst: number; total: number;
}
export interface ToEnter {
  kind: BillKind; vendor_id: string; vendor_name: string; ref_line_id: string; doc_id: string; doc_number: string | null; description: string;
  qty: number; unit: string; rate: number | null; gst_rate: number; hsn: string | null; order_id: string | null; done_at: string | null;
}
export interface Payable {
  vendor_id: string; vendor_name: string; is_msme: boolean; payment_days: number | null; bills: number; left_to_pay: number;
  overdue: number | null; due_7: number | null; next_due: string | null;
}
export interface VendorPayment {
  id: string; number: string; vendor_id: string; vendor_name: string; paid_on: string; mode: string; reference: string | null; amount: number;
  note: string | null; status: 'done' | 'cancelled'; cancel_reason: string | null; created_by_name: string | null; created_at: string;
  bills: { bill_id: string; number: string; vendor_bill_no: string | null; amount: number }[];
}
export interface CreditNote {
  id: string; number: string | null; invoice_id: string; invoice_number: string; order_id: string; order_number: string; customer_name: string;
  reason: string; status: 'draft' | 'to_approve' | 'issued' | 'cancelled'; note_date: string | null; taxable: number; gst_rate: number;
  cgst: number; sgst: number; igst: number; total: number; note: string; refund_amount: number; refund_number: string | null;
  refund_on: string | null; refund_mode: string | null; refund_ref: string | null; created_by_name: string | null; created_at: string;
  approved_by_name: string | null; cancel_reason: string | null; order_refund_due: number; can_decide: boolean;
}
export interface DebitNote {
  id: string; number: string | null; vendor_id: string; vendor_name: string; bill_id: string | null; bill_number: string | null;
  vendor_bill_no: string | null; reason: string; status: 'draft' | 'issued' | 'cancelled'; note_date: string | null; taxable: number;
  gst_rate: number; total: number; note: string; created_at: string; cancel_reason: string | null;
}
export interface CashPoint {
  id: string; name: string; place: string | null; keeper_ids: string[]; is_active: boolean; keepers: { id: string; name: string }[];
  last_closed: string | null; cash_in_hand: number | null; is_mine: boolean; can_edit: boolean;
}
export interface CashClosing {
  id: string; cash_point_id: string; cash_point_name: string; day: string; opening: number; receipts: number; paid_out: number;
  paid_out_note: string | null; deposited: number; deposit_ref: string | null; expected: number; counted: number; difference: number;
  reason: string | null; status: 'submitted' | 'verified'; closed_by_name: string | null; closed_at: string; verified_by_name: string | null;
  verify_note: string | null;
}
export interface TallyExport {
  id: string; from_date: string; to_date: string; kinds: string[]; vouchers: number; status: 'done' | 'undone'; created_by_name: string | null;
  created_at: string; undo_reason: string | null; counts: Record<string, number> | null;
}
export interface AcVendor {
  id: string; name: string; gstin: string | null; city: string | null; pan: string | null; payment_days: number; is_msme: boolean;
  tds_section: string | null; tds_rate: number | null; is_contractor: boolean;
}

export const PAY_MODE: Record<string, string> = { bank: 'Bank transfer', upi: 'UPI', cheque: 'Cheque', cash: 'Cash', razorpay: 'Razorpay' };
export const CN_REASON: Record<string, string> = {
  price_correction: 'Price correction', return: 'Goods returned', discount: 'Discount after sale', other: 'Other',
};
export const DN_REASON: Record<string, string> = {
  rejected: 'Goods rejected', rate_difference: 'Rate difference', shortage: 'Short supply', other: 'Other',
};
export const TALLY_KIND: Record<string, string> = {
  sales: 'Sales invoices', receipt: 'Receipts from customers', credit_note: 'Credit notes', refund: 'Refunds to customers',
  purchase: 'Vendor bills', payment: 'Payments to vendors', debit_note: 'Debit notes',
};
export const TALLY_LEDGER_LABEL: Record<string, string> = {
  sales: 'Sales (by GST rate)', sales_return: 'Sales returns', output_cgst: 'Output CGST', output_sgst: 'Output SGST', output_igst: 'Output IGST',
  input_cgst: 'Input CGST', input_sgst: 'Input SGST', input_igst: 'Input IGST', purchase: 'Purchases (by GST rate)', job_work: 'Outside work charges',
  contractor: 'Installation contractor charges', other: 'Other expenses', tds: 'TDS payable (by section)', round_off: 'Round off',
  bank: 'Bank account', cash: 'Cash', razorpay: 'Razorpay clearing',
};

export const GST_RATES = [0, 5, 12, 18, 28];
export const ymdLocal = (d: Date) => `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;

/** A Tally import file (XML) from the export's vouchers. Amounts > 0 are debits. */
export interface TallyVoucher { type: string; number: string; date: string; party: string; gstin?: string | null; narration?: string;
  vendor_bill_no?: string | null; lines: { ledger: string; amount: number }[] }
const esc = (s: string) => s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');
export function tallyXml(company: string, vouchers: TallyVoucher[]) {
  const v = vouchers.map((x) => {
    const lines = x.lines.map((l) => {
      const dr = l.amount > 0;
      return `<ALLLEDGERENTRIES.LIST><LEDGERNAME>${esc(l.ledger)}</LEDGERNAME><ISDEEMEDPOSITIVE>${dr ? 'Yes' : 'No'}</ISDEEMEDPOSITIVE>` +
        `<ISPARTYLEDGER>${l.ledger === x.party ? 'Yes' : 'No'}</ISPARTYLEDGER><AMOUNT>${(-l.amount).toFixed(2)}</AMOUNT></ALLLEDGERENTRIES.LIST>`;
    }).join('');
    return `<TALLYMESSAGE xmlns:UDF="TallyUDF"><VOUCHER VCHTYPE="${esc(x.type)}" ACTION="Create">` +
      `<DATE>${x.date.replace(/-/g, '')}</DATE><VOUCHERTYPENAME>${esc(x.type)}</VOUCHERTYPENAME><VOUCHERNUMBER>${esc(x.number)}</VOUCHERNUMBER>` +
      `<PARTYLEDGERNAME>${esc(x.party)}</PARTYLEDGERNAME>${x.gstin ? `<PARTYGSTIN>${esc(x.gstin)}</PARTYGSTIN>` : ''}` +
      `${x.vendor_bill_no ? `<REFERENCE>${esc(x.vendor_bill_no)}</REFERENCE>` : ''}<NARRATION>${esc(x.narration || '')}</NARRATION>` +
      `<PERSISTEDVIEW>Accounting Voucher View</PERSISTEDVIEW>${lines}</VOUCHER></TALLYMESSAGE>`;
  }).join('\n');
  return `<?xml version="1.0" encoding="UTF-8"?>\n<ENVELOPE><HEADER><TALLYREQUEST>Import Data</TALLYREQUEST></HEADER><BODY><IMPORTDATA>` +
    `<REQUESTDESC><REPORTNAME>Vouchers</REPORTNAME><STATICVARIABLES><SVCURRENTCOMPANY>${esc(company)}</SVCURRENTCOMPANY></STATICVARIABLES></REQUESTDESC>` +
    `<REQUESTDATA>\n${v}\n</REQUESTDATA></IMPORTDATA></BODY></ENVELOPE>\n`;
}

export function download(name: string, content: BlobPart, type: string) {
  const url = URL.createObjectURL(new Blob([content], { type }));
  const a = document.createElement('a'); a.href = url; a.download = name; document.body.appendChild(a); a.click(); a.remove();
  setTimeout(() => URL.revokeObjectURL(url), 2000);
}
