// Chapter 9 · Accounts.
const { tour, card } = require('./_tour');

module.exports = { steps: [
  card('Accounts', 'Every rupee in and out, checked, matched and sent to Tally', 'Chapter 9',
    'Chapter nine. Accounts. Every rupee coming in, every rupee going out. Checked, matched, and sent to Tally without typing it twice.'),
  tour('/accounts', 'Accounts day', 'What is waiting on Accounts today', 'The Accounts day. Money coming in, money going out, and the daily checks. Tap a tile to do it.'),
  tour('/accounts/invoices', 'Invoices', 'GST tax invoices for made orders', 'Invoices. G S T tax invoices drafted from the order: tax split worked out from the site, advances adjusted, H S N codes, round-off. Raise it before the order leaves the factory.'),
  tour('/accounts/balances', 'Balances to collect', 'Made but not fully paid', 'Balances to collect. Orders that are made but not fully paid. Pay-first customers cannot get their goods until this is zero.'),
  tour('/accounts/bank', 'Bank matching', 'Load the statement, confirm in one tap', 'Bank matching. Load the bank statement, and every receipt is matched to the payment and the order it belongs to. Confirm with one tap.'),
  tour('/accounts/bills', 'Vendor bills', 'Billed against what was actually received', 'Vendor bills. Entered against what we actually received and passed in quality check. We only pay for what came in good, with TDS worked out automatically.'),
  tour('/accounts/payables', 'Payments to make', 'MSME vendors first, within 45 days', 'Payments to make. What we owe vendors on approved bills. Small businesses registered as MSME must be paid within forty five days, so they come first.'),
  tour('/accounts/cash-forecast', 'Cash forecast', '13 weeks of money in and out', 'The cash forecast. Money in and out, week by week, for the next thirteen weeks, starting from today’s bank balance. No more surprises at month end.'),
  tour('/accounts/gst-match', 'GST purchase match', 'Our bills against GSTR-2B', 'G S T purchase match. Our purchase bills checked against what vendors have actually filed, before we claim input G S T.'),
  tour('/accounts/credit-notes', 'Credit and debit notes', 'Corrections after a bill', 'Credit and debit notes. Corrections after a bill, with G S T split like the original.'),
  tour('/accounts/cash', 'Cash closing', 'Every cash point closes daily', 'Cash closing. Every showroom counts its cash at the end of the day. Deposits are checked against the bank slip. Any difference needs a reason.'),
  tour('/accounts/exports', 'Exports', 'Papers for orders going abroad', 'Exports. Orders going abroad, the proforma, the commercial invoice, the packing list, and the e-B R C when the money arrives.'),
  tour('/accounts/tally', 'Send to Tally', 'One file for the Sr. Accountant', 'Send to Tally. One file of sales, receipts, bills, payments and notes, for the Senior Accountant to import into Tally. Nothing is typed twice, and nothing is posted twice.'),
  tour('/accounts/ca-pack', 'Monthly pack for the CA', 'Everything the CA needs, one Excel file', 'And the monthly pack for our C A. Everything needed for G S T returns and the books, for one month, in one Excel file.'),
]};
