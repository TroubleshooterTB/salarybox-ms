// "What's new": a short note per change, newest first. Each person sees a dot until they open it.
export interface NewsItem { id: string; date: string; title: string; body: string; href?: string }
export const WHATS_NEW: NewsItem[] = [
  { id: '2026-12-23-approvals', date: '23 Dec 2026', title: 'All your approvals in one list', body: 'Discounts, purchase orders, bills, costing prices, leave and claims. Swipe right on a phone to approve, or approve all routine ones at once.', href: '/approvals' },
  { id: '2026-12-23-voice', date: '23 Dec 2026', title: 'Speak instead of typing', body: 'Tap the microphone on the enquiry form, notes and factory tablet and speak in English, Hindi or Marathi.' },
  { id: '2026-12-23-card', date: '23 Dec 2026', title: 'Scan a visiting card into an enquiry', body: 'On New enquiry, tap "Scan a visiting card": the name, firm, phone, email and GSTIN fill in.', href: '/sales/leads/new' },
  { id: '2026-12-23-tomorrow', date: '23 Dec 2026', title: "Tomorrow's plan at 7 pm", body: 'Follow-ups, visits and collaborator meetings for tomorrow, with a route on the map.', href: '/sales/tomorrow' },
  { id: '2026-12-23-team', date: '23 Dec 2026', title: 'My team and the thank-you wall', body: 'Managers see who is in and whose work is late. Everyone can thank a colleague and see birthdays and work anniversaries.', href: '/me/team' },
  { id: '2026-12-23-phone', date: '23 Dec 2026', title: 'Search by phone number', body: 'Type a phone number in Search to find the customer, their enquiries and orders.', href: '/search' },
  { id: '2026-12-23-projects', date: '23 Dec 2026', title: 'Projects, GSTIN and more contacts', body: 'Enquiries take a GSTIN, site supervisor, second and third contact, and the project they belong to.' },
];
