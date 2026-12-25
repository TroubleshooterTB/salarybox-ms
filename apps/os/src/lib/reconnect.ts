// Reconnect: quiet architects, designers, builders and past buyers on each salesperson's daily list.

export interface ReconnectRow {
  id: string; contact_id: string; name: string; salutation: string | null; kind: string; city: string | null;
  phone: string | null; email: string | null; company: string | null; status: string;
  past_orders: number; past_value: number; past_quotes: number; last_business_on: string | null; last_touch_on: string | null;
  priority: number; next_on: string | null; attempts: number; last_outcome: string | null; last_note: string | null;
  assigned_why: string; assigned_to: string | null; lead_id: string | null; rank: string;
}
export interface ReconnectScore {
  on_list: number; contacted: number; talking: number; enquiries: number; wins: number; win_value: number; bonus: number;
  bonus_each: number; bonus_min_order: number;
}

export const KIND_LABEL: Record<string, string> = {
  architect: 'Architect', interior_designer: 'Interior designer', pmc: 'PMC', builder: 'Builder', developer: 'Developer',
  purchase_manager: 'Purchase manager', customer: 'Past customer', partner: 'Partner', other: 'Contact',
};
export const OUTCOMES: { code: string; label: string; hint: string }[] = [
  { code: 'no_answer', label: 'No answer', hint: 'We try again in 3 days' },
  { code: 'sent_info', label: 'Sent catalogue / profile', hint: 'Follow up in a week' },
  { code: 'call_back', label: 'Call back on a date', hint: 'Pick the date' },
  { code: 'interested', label: 'Interested, talking', hint: 'Follow up in 3 days' },
  { code: 'not_now', label: 'Not now', hint: 'Rest for a while' },
  { code: 'not_interested', label: 'Not interested', hint: 'Say why' },
  { code: 'wrong_number', label: 'Wrong number', hint: 'Say what you found' },
];
export const OUTCOME_LABEL: Record<string, string> = {
  ...Object.fromEntries(OUTCOMES.map((o) => [o.code, o.label])), enquiry: 'Enquiry made', won: 'Won back', assigned: 'Put on the list',
};
export const STATUS_LABEL: Record<string, string> = {
  waiting: 'To call', talking: 'Talking', resting: 'Resting', enquiry: 'Enquiry made', won: 'Won back',
  not_interested: 'Not interested', wrong_number: 'Wrong number', active_again: 'Came back by themselves',
};

export function reconnectName(r: Pick<ReconnectRow, 'name' | 'salutation'>) {
  return [r.salutation, r.name].filter(Boolean).join(' ');
}
export function isCollaborator(kind: string) {
  return ['architect', 'interior_designer', 'pmc', 'builder', 'developer', 'purchase_manager'].includes(kind);
}

/** Why this contact is worth a call, in one line. */
export function reconnectWhy(r: ReconnectRow, money: (n: number) => string) {
  const parts: string[] = [];
  if (r.past_orders > 0) parts.push(`${r.past_orders} ${r.past_orders === 1 ? 'order' : 'orders'} · ${money(r.past_value)}`);
  else if (r.past_quotes > 0) parts.push(`${r.past_quotes} ${r.past_quotes === 1 ? 'quote' : 'quotes'}, no order yet`);
  const last = r.last_touch_on || r.last_business_on;
  if (last) parts.push(`quiet since ${new Date(last).toLocaleDateString('en-IN', { month: 'short', year: 'numeric' })}`);
  else parts.push('never followed up');
  return parts.join(' · ');
}

/** The opening message for WhatsApp or email: warm, about them, with something new. */
export function reconnectMessage(r: ReconnectRow, me: string, link?: string) {
  const hi = `Hello ${reconnectName(r) || 'there'}, this is ${me} from Minimal Stroke.`;
  const body = isCollaborator(r.kind)
    ? `It has been a while since we worked together. We have launched new collections and finishes this season, and I would love to show them to you for your current projects.`
    : r.past_orders > 0
      ? `Thank you again for choosing us${r.city ? ' for your home in ' + r.city : ''}. We have new collections this season, and I thought you would like to see them.`
      : `We spoke some time back about furniture for your space. We have new collections and offers this season.`;
  const ask = link ? `Here is our latest catalogue: ${link}` : '';
  const close = isCollaborator(r.kind) ? 'Could we meet for 15 minutes this week, at your office or our showroom?' : 'Is there a space you are planning now? Happy to help.';
  return [hi, body, ask, close].filter(Boolean).join('\n\n');
}
