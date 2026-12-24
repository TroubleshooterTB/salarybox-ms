// First-time guided tours, one per screen. A step points at a marked part of the screen (data-tour="…"); when that
import type { Action } from '@/lib/os';
// part isn't on screen (phone, or not shown to this person) the step shows in the middle instead.
// Plain words only. A tour shows once per person per device; "Show me around" in Help plays it again.
export interface TourStep { target?: string; title: string; body: string }
export interface Tour { id: string; match: RegExp; module?: [string, Action]; steps: TourStep[] }

const MENU = '[data-tour=menu],[data-tour=menu-button]';

export const TOURS: Tour[] = [
  { id: 'home-v1', match: /^\/home$/, steps: [
    { title: 'Welcome to Minimal Stroke OS', body: 'This is My day: everything waiting for you today, in one place. Here is a 1-minute look around.' },
    { target: '[data-tour=page]', title: 'Your day at a glance', body: 'The tiles count what needs you. Tap a tile or a line in "Next up" to open it.' },
    { target: '[data-tour=search]', title: 'Find anything', body: 'Type a name, phone number, order or product number. Phone numbers work with or without spaces.' },
    { target: '[data-tour=create]', title: 'Create new', body: 'Start a new enquiry, quote, request or note from anywhere.' },
    { target: MENU, title: 'Your areas', body: 'The menu shows only the areas you work in. Ask the GM if something is missing.' },
    { target: '[data-tour=help]', title: 'Help is always here', body: 'Alerts, what\'s new, Ask the ERP and Report a problem. Use "Show me around" in Help to see this tour again.' },
  ] },
  { id: 'pipeline-v1', match: /^\/sales\/pipeline/, module: ['sales.leads', 'view'], steps: [
    { target: '[data-tour=page]', title: 'Your pipeline', body: 'Every open enquiry by stage. Red means a follow-up is late.' },
    { title: 'Move a deal', body: 'Open an enquiry to log a call, set the next follow-up and move it to the next stage. A lost enquiry needs a reason.' },
    { target: '[data-tour=create]', title: 'New enquiry', body: 'A walk-in or a call: Create new → Enquiry. Paste a WhatsApp message and the form fills itself.' },
  ] },
  { id: 'lead-v1', match: /^\/sales\/leads\/[^/]+$/, module: ['sales.leads', 'view'], steps: [
    { target: '[data-tour=page]', title: 'One enquiry', body: 'Everything about this customer: calls, WhatsApp, visits, quotes and files.' },
    { title: 'Always set the next follow-up', body: 'After every call, write what was said and pick the next date. The system reminds you; nobody has to chase you.' },
    { title: 'Quotes', body: 'Start with a Selection quote (options, no total), then the Final quote. Discounts above your limit go to your manager in one tap.' },
    { title: 'More for this enquiry', body: 'At the bottom: partner, marketing, files, and the request if a customer asks us to forget their details.' },
  ] },
  { id: 'quote-v1', match: /^\/sales\/quotes\/[^/]+$/, module: ['sales.quotes', 'view'], steps: [
    { target: '[data-tour=page]', title: 'Building a quote', body: 'Add products from the catalogue, set quantity and discount. Totals and GST are worked out for you.' },
    { title: 'Material choices', body: 'For each product, pick the fabric, wicker or rope and powder coat with the swatches. Different pieces can have different choices.' },
    { target: '[data-tour=actions]', title: 'Send it', body: 'Print or share the PDF on WhatsApp. If a discount needs approval, the button tells you who it went to.' },
  ] },
  { id: 'order-v1', match: /^\/orders\/[^/]+$/, module: ['sales.orders', 'view'], steps: [
    { target: '[data-tour=page]', title: 'One order, start to finish', body: 'The bar at the top shows where the order is: design, factory, dispatch, installation.' },
    { title: 'The next step', body: 'The highlighted box says what has to happen next and who is doing it. Finished sections fold away.' },
    { title: 'Before the factory starts', body: 'Advance received, client PO or signed quote, materials approved by the customer and site details: all four must be green.' },
  ] },
  { id: 'production-v1', match: /^\/production$/, module: ['production', 'view'], steps: [
    { target: '[data-tour=page]', title: 'The factory today', body: 'Job cards by work centre: what is waiting, running and late.' },
    { title: 'Tablets on the floor', body: 'Workers scan their badge on the work-centre tablet to start and finish a job. It keeps working when the Wi-Fi drops.' },
  ] },
  { id: 'stores-v1', match: /^\/stores$/, module: ['inventory', 'view'], steps: [
    { target: '[data-tour=page]', title: 'Stores', body: 'Deliveries to receive today, quality checks, material to give to the factory and today\'s count.' },
    { title: 'Count without looking', body: 'Today\'s count hides what the system expects. Just count and type what you see.' },
  ] },
  { id: 'purchase-v1', match: /^\/purchase$/, module: ['purchase', 'view'], steps: [
    { target: '[data-tour=page]', title: 'Purchase', body: 'Items to buy, purchase orders waiting for your approval and late deliveries.' },
    { title: 'Drafted for you', body: 'Shortages from orders become draft purchase orders to the preferred vendor at the agreed rate. You check and approve.' },
  ] },
  { id: 'accounts-v1', match: /^\/accounts$/, module: ['accounts', 'view'], steps: [
    { target: '[data-tour=page]', title: 'Accounts', body: 'Payments to verify, invoices to raise, bills to pay (MSME first) and the Tally export.' },
    { title: 'No typing twice', body: 'Invoices, receipts and bills go to Tally with the export. Each one is marked once sent, so nothing posts twice.' },
  ] },
  { id: 'service-v1', match: /^\/service$/, module: ['service', 'view'], steps: [
    { target: '[data-tour=page]', title: 'After-sales', body: 'Customer problems as tickets, each with a call-back time and a fix-by date.' },
    { title: 'Warranty is checked for you', body: 'The system checks the warranty from the delivery date. Repairs not covered get a charge the customer accepts on their link.' },
  ] },
  { id: 'products-v1', match: /^\/products$/, module: ['catalogue', 'view'], steps: [
    { target: '[data-tour=page]', title: 'Products', body: 'The live catalogue with photos, sizes and MRP. Search by name or code.' },
    { title: 'Selling offline', body: 'At an exhibition? Sales kit → Use offline saves the catalogue on your phone.' },
  ] },
  { id: 'noticed-v1', match: /^\/noticed$/, steps: [
    { target: '[data-tour=page]', title: 'Things noticed', body: 'Small things to put right, sent to the person whose area it is. Mark it done with a photo; nobody else sees your items.' },
  ] },
];

export const tourFor = (path: string) => TOURS.find((t) => t.match.test(path)) || null;
export const tourSeenKey = (uid: string, id: string) => `ms-tour-${uid}-${id}`;
