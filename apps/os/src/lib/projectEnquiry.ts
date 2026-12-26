// Project enquiry reader: labels shared by the list and the enquiry page.
export const PENQ_STATUS: Record<string, [string, 'neutral' | 'warn' | 'ok' | 'bad' | 'accent']> = {
  new: ['Files to read', 'warn'], review: ['Checking the list', 'accent'], quote_made: ['Quote made', 'ok'], cancelled: ['Cancelled', 'neutral'],
};
export const PRICE_STATUS: Record<string, [string, 'neutral' | 'warn' | 'ok' | 'bad' | 'accent']> = {
  same: ['Catalogue price', 'ok'], ok: ['Priced at size', 'ok'], manual: ['Price typed', 'accent'], estimate: ['Estimate', 'warn'],
  needs_costing: ['Needs Costing', 'bad'], no_match: ['No match', 'bad'], buy_in: ['Buy in', 'neutral'],
};
export const ITEM_KIND: Record<string, string> = { make: 'We make', joinery: 'Joinery', custom: 'Custom piece', buy_in: 'Buy in' };
export const SIZE_LABELS: [string, string][] = [['l', 'W'], ['w', 'D'], ['h', 'H'], ['sh', 'SH'], ['bh', 'BH'], ['dia', 'Dia']];
