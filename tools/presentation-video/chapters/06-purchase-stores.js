// Chapter 6 · Purchase and stores.
const { tour, card } = require('./_tour');

module.exports = { steps: [
  card('Purchase and stores', 'Buy the right material, at the agreed rate, before the factory needs it', 'Chapter 6',
    'Chapter six. Purchase and stores. The right material, from the right vendor, at the agreed rate, before the factory needs it. And always knowing what is on our shelves.'),
  tour('/purchase', 'Purchase day', 'What to buy today, and what is late', 'The Purchase Manager’s day. Purchase orders waiting for approval, late deliveries, items to buy, stock below its minimum, count differences, and orders drafted by the system overnight.'),
  tour('/purchase/requests', 'Items to buy', 'Worked out from locked materials lists', 'Items to buy. Worked out automatically from every order’s materials list, from stock below its minimum, and from requests. Nobody has to remember to order fabric for a customer.'),
  tour('/purchase/forecast', 'Material forecast', 'What open enquiries will probably need', 'The material forecast. What our open enquiries will probably need, from their quotes and cost sheets, weighted by how sure the salesperson is. And which shades customers are choosing. Buy ahead, never run short.'),
  tour('/purchase/orders', 'Purchase orders', 'Approved by the Purchase Manager, received by stores', 'Purchase orders. Every one needs the Purchase Manager’s approval before it goes to the vendor as a P D F on WhatsApp or email. The vendor confirms the date on a link, and stores receive against it.'),
  tour('/purchase/outside', 'Job work', 'Coating, cushions, wood work by vendors', 'Job work. Challans for work done by vendors: powder coating, cushions, wood work, polish. Stores make them from the order’s making steps, and you see what is with which vendor and when it is due back.'),
  tour('/purchase/quotes', 'Quote requests', 'Two or three vendors, side by side', 'Quote requests. Ask two or three vendors for a price, compare them side by side, and choose one. The chosen rate becomes the vendor’s agreed rate, and Costing sees it.'),
  tour('/purchase/vendors', 'Vendors', 'Who we buy from, their terms and agreed rates', 'Vendors. Who we buy from, their terms, MSME status, and what each supplies at an agreed rate. The starred vendor is used for automatic orders.'),
  tour('/purchase/rates', 'Job work rate card', 'What each vendor charges per product', 'The job work rate card. What each vendor charges per product for wood work, polish and other job work. New job work orders fill these rates by themselves. A higher rate needs approval.'),
  tour('/purchase/bills', 'Bills to approve', 'Bills above what was received or agreed', 'Bills to approve. A vendor bill that charges more than we received, or above the agreed rate, stops here. We pay only for what came in good.'),
  tour('/purchase/scores', 'Vendor scores', 'On time and rejected, last six months', 'Vendor scores. On time percentage and rejected percentage for every vendor, deliveries and job work. Below eighty percent on time, or above five percent rejected, and the vendor is flagged.'),
  tour('/purchase/items', 'Stock items', 'How each material is stocked', 'Stock items. How every material is stocked, its unit, its minimum and maximum, worked out automatically from ninety days of usage and the vendor’s delivery time.'),
  tour('/stores', 'Deliveries due', 'What vendors are bringing in', 'Now the stores. Deliveries due: what vendors are bringing in today. Tap one when it arrives and record what came, with photos and the shade batch.'),
  tour('/stores/qc', 'Quality check', 'Quantity, size, finish and shade', 'Quality check at the gate. Every delivered item is checked against the purchase order: quantity, size, finish and shade. Only what passes can be used.'),
  tour('/stores/issue', 'Give to factory', 'Kept-aside material, given per order', 'Give to factory. Each order’s material is kept aside for it, from one shade batch so colours match. The stores keeper gives it to the floor and takes back what is left.'),
  tour('/stores/outside/at-vendors', 'Job work at vendors', 'What is out, and when it comes back', 'Job work at vendors. What is out with which vendor, when it is due back, and what the vendor last said on their link.'),
  tour('/stores/coating', 'Coating by colour', 'Frames grouped by colour for the coater', 'Coating by colour. Frames waiting for powder coating, grouped by colour, so each colour goes to the coater in one batch. Fewer trips, fewer mistakes.'),
  tour('/stores/transfers', 'Transfers', 'Stock to plants, showrooms and partners', 'Transfers. Move stock between plants, to a showroom, or to a partner, on a delivery challan, checked in at the other end.'),
  tour('/stores/count', 'Today’s count', 'A few items every day', 'Today’s count. A few items every day, so the system always matches the shelves. The counter writes what they see, without being shown what the system expects.'),
  tour('/stores/stock', 'Stock in hand', 'Search by item, shade or batch', 'And stock in hand. Search by item, shade or batch. Kept aside means it belongs to a customer order, and nobody else may use it.'),
]};
