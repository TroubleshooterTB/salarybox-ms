// Chapter 4 · Orders: the order page, its tabs, and the start-up and verification screens.
const { tour, card } = require('./_tour');
const tab = (name, say, extra) => ({ say, do: async (h) => { await h.click(h.page.getByRole('button', { name: new RegExp('^' + name + '( \\d+)?$') }).first(), 1500).catch(() => {}); await h.scroll(400, 2500); if (extra) await extra(h); } });

module.exports = { steps: [
  card('Orders', 'One order record, from booking to handover. Every department sees the same truth.', 'Chapter 4',
    'Chapter four. Orders. In the past, an order lived in ten places. A WhatsApp group, an Excel sheet, a file in the office, and somebody’s memory. Now, every order has one page, and every department sees the same truth.'),
  { pre: (h) => h.go(h.state.order || '/orders/all', 2500),
    say: 'This is Mrs. Kulkarni’s order, the one we just booked. At the top, the progress bar from booked to handed over, and the next step in plain words. Nobody needs to ask where an order stands.',
    do: async (h) => { await h.banner('The order page', 'Booked → made → delivered → installed'); await h.spot('Next step', 3000).catch(() => {}); } },
  tab('Overview', 'The overview: the customer, the salesperson, the promised date, the forecast date worked out from the factory load, and the order value against what has been paid.'),
  tab('Items', 'Items: every piece, its size, its finish choices and its picture. Exactly what the customer approved, locked, so the factory makes exactly that.'),
  tab('Factory', 'Factory: the materials list and making steps for each piece, the factory order, and how far each piece has moved on the floor.'),
  tab('Money', 'Money: the advance, every payment, what Accounts has verified, the invoice, and the balance before dispatch. With a U P I code the customer can scan to pay.'),
  tab('Files and notes', 'Files and notes: the signed quote, drawings, photos and the whole timeline. Who did what, and when.'),
  tab('More', 'And more: change requests, priority requests, delay notices, the customer tracking link, installation and after-sales. Everything about this order, on one page.'),
  tour('/orders/all', 'All orders', 'Every order and where it stands', 'All orders. Every order, and where it stands, with the factory stage. Even the old Odoo orders are here, with their old numbers. Search by name, number or phone.'),
  tour('/orders', 'Order start-up', 'Waiting for the four checks', 'Order start-up. Booked orders wait here until the four checks are done: advance, purchase order or signed quote, materials approved, and site details. Ready to release on top, waiting below.'),
  tour('/orders/payments', 'Payments to verify', 'Accounts checks every payment against the bank', 'Payments to verify. When a salesperson records a payment, it does not count until Accounts checks it against the bank statement, the cash box or the cheque. No more advance on paper only.'),
  tour('/orders/documents', 'Documents to verify', 'The PO or signed quote matches the order', 'Documents to verify. Admin checks that the customer purchase order or signed quote matches the order. Customer, items, value and terms.'),
  tour('/orders/tasks', 'Order start-up tasks', 'Every department’s tasks, with an owner and a date', 'And the start-up tasks for every order. Purchase, production, stores, dispatch. Each with an owner and a due date. When a task is late, the system chases it, not you.'),
]};
