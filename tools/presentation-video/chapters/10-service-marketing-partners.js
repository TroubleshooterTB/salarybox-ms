// Chapter 10 · After-sales, marketing and partners.
const { tour, card } = require('./_tour');

module.exports = { steps: [
  card('After-sales, marketing and partners', 'Look after every customer, grow the brands, grow the network', 'Chapter 10',
    'Chapter ten. After-sales, marketing and partners. Looking after every customer for years, growing our three brands, and growing our network of dealers and franchises.'),
  tour('/service', 'Service tickets', 'Owned by the salesperson who sold it', 'Service tickets. Any problem with a delivered order becomes a ticket, owned by the salesperson who sold it until it is fixed. Warranty is checked automatically from the delivery date and the materials.'),
  tour('/service/spares', 'Spare parts', 'With the shade of the original piece', 'Spare parts, with the exact fabric and shade of the original piece, moving from request to fitted.'),
  tour('/service/care', 'Yearly care calls', 'Every delivery anniversary', 'Yearly care calls. On every delivery anniversary, we call the customer about care, covers and re-cushioning. Happy customers buy again.'),
  tour('/service/rates', 'Repair rates', 'Work warranty does not cover', 'Repair rates, for work the warranty does not cover. Prices include G S T.'),
  tour('/marketing', 'Campaigns and events', 'What each campaign cost and brought back', 'Marketing. What each ad campaign or exhibition cost, the enquiries and orders it brought, and what came back for each rupee. We spend where it works.'),
  tour('/marketing/calendar', 'Post calendar', 'Instagram, Facebook, YouTube and the website', 'The post calendar. What goes out on Instagram, Facebook, YouTube and the website, and on which day. The General Manager approves every post.'),
  tour('/marketing/library', 'Photo library', 'Approved photos, videos and brochures', 'The photo library. Approved photos, videos and brochures for each brand. Photos from finished installations arrive here by themselves, with the customer’s consent.'),
  tour('/marketing/broadcasts', 'Messages to customers', 'Only to customers who said yes', 'Messages to customers. Offers and new launches by email, only to customers who said yes, with a link to stop.'),
  tour('/marketing/referrals', 'Referrals', 'A code for every delivered customer', 'Referrals. Every delivered customer gets a code. When a friend they send buys and pays, they earn a reward.'),
  tour('/marketing/reviews', 'Google reviews', 'A reply ready for every review', 'Google reviews. Every review with a reply ready to paste. Three stars or less alerts marketing and operations straight away.'),
  tour('/network', 'Partners', 'Dealers, franchises, export partners and architects', 'Partners. Dealers, franchises, export partners and architects. Their brands and discount, credit, territory, targets and logins, all managed here.'),
  tour('/network/orders', 'Partner orders', 'Custom items priced the same working day', 'Partner orders. Partners order from their own portal. Catalogue items are accepted automatically within their credit. Custom items get our price the same working day.'),
  tour('/network/requests', 'Partner requests', 'Answered within the reply time', 'Partner requests. Training, marketing material, display pieces and queries, each answered within its reply time.'),
  tour('/network/samples', 'Sample sets', 'Swatches and catalogues per brand', 'Sample sets. Each brand’s box of swatches and catalogues, added automatically to a new partner’s first order.'),
  tour('/network/showrooms', 'Our showrooms', 'Brands, manager, target and hours', 'Our showrooms. Brands on display, the manager, the target and opening hours. Each one has its own stock place for display pieces.'),
  tour('/network/fees', 'Collaborations', 'What we pass on to collaborators', 'And collaborations. What we pass on to architects and designers for the orders they bring, due once the customer pays in full.'),
]};
