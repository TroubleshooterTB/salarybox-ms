// Chapter 5 · Products, design and new products, costing.
const { tour, card } = require('./_tour');

module.exports = { steps: [
  card('Products, design and costing', 'What we sell, how we design it, and exactly what it costs us', 'Chapter 5',
    'Chapter five. Products, design and costing. What we sell, how we design it, and what it really costs us to make.'),
  tour('/products', 'Products', 'Every product with photos, size and price', 'Products. Every product we sell, with its photos, size and price, by brand, collection and category. Six hundred products, one clean catalogue.'),
  { pre: async (h) => { await h.go('/products', 2000); const a = h.page.locator('main a[href^="/products/"]').filter({ hasNotText: /New product|approve|Collections/i }).first(); if (await a.count()) { await a.click(); await h.sleep(3000); } },
    say: 'Open a product, and see everything about it: its photos, specification, size, materials and finish slots, its price history, the cost sheet behind it, and every quote it was sold in.',
    do: async (h) => { await h.banner('A product', 'Photos, specification, price and history'); await h.scroll(600, 3000); await h.scroll(600, 2500); } },
  tour('/products/new', 'New product', 'Basics, then photos and finishes, then the GM', 'A new product starts with the basics. Then photos and finishes, then it goes to the General Manager. Sales can quote it only once it is approved.'),
  tour('/products/approvals', 'Products to approve', 'New products and price changes', 'Products to approve. New products and price changes from Design, Marketing or Costing. Nothing reaches a customer until the General Manager approves it.'),
  tour('/products/collections', 'Collections and categories', 'Suave, Metro… and what each product is', 'Collections and categories. Collections group a brand’s products by look. Categories say what a product is: a sofa, a swing, a dining table.'),
  tour('/design', 'Design jobs', 'Custom lines go to a designer', 'Design. Every custom piece from a released order becomes a design job, given to the designer with the fewest open jobs. Drawings go to the customer for approval, technical drawings to the Design Lead, and then the factory.'),
  tour('/design/team', 'Team board', 'Who has how many jobs', 'The team board. Who is carrying how many jobs. When someone is on leave or overloaded, move their jobs in one tap.'),
  tour('/design/npd', 'New products', 'From an idea to the catalogue', 'New products. Ideas from anyone on staff are shortlisted by the Design Lead, then pass concept, drawing, prototype, costing and sign-off, all the way into the catalogue.'),
  tour('/costing', 'Costing queue', 'Custom items from Sales, priced within 24 hours', 'Costing. The queue of custom items from Sales, each with a twenty four hour timer. Start from a similar cost sheet, price it, and Sales gets only the M R P.'),
  tour('/costing/sheets', 'Cost sheets', '586 sheets, totals from today’s rates', 'Cost sheets. Every product’s cost: aluminium, steel, wicker, fabric, labour, coating, hardware, overheads. Totals are worked out from the lines and today’s approved rates. No typing errors, no wrong formulas.',
    { do: async (h) => { const a = h.page.locator('main a[href^="/costing/sheets/"]').first(); if (await a.count()) { await a.click(); await h.sleep(3000); await h.scroll(600, 3000); } } }),
  tour('/costing/sizes', 'Size pricing', 'A new size is priced automatically', 'Size pricing. For each product, set once how each cost grows with the size. After that, when a customer wants a bigger swing, the price of the new size appears on the quote automatically.'),
  tour('/costing/rates', 'Rates', 'Material and process rates, with history', 'Rates. Every material and process rate used by every cost sheet. When aluminium goes up, change it once here, the General Manager approves, and every cost updates, with a report of what it does to our margins.'),
  tour('/costing/prices', 'MRP changes', 'Approved MRP changes, with an effective date', 'M R P changes. Approved from a cost sheet by the General Manager or M D. Quotes already sent keep their price until they expire.'),
  tour('/costing/settings', 'Costing settings', 'Multipliers, margin floors and channel discounts', 'And costing settings. Price multipliers per brand, margin floors, channel discounts and wastage. One change here recalculates every sheet.'),
]};
