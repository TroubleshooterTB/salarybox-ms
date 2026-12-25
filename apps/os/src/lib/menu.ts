// The one menu for the whole app. Every area and page lives here; the sidebar shows a person only the areas whose
// module is switched on for them and the pages their role may open. The database still checks every action.
import type { Action } from '@/lib/os';

/** more: folded under "More" in the menu, to keep the list short. */
/** wide: only for people who see more than their own work in that module (managers, planners), not floor staff. */
export interface MenuPage { href: string; label: string; module?: string | null; action?: Action; exact?: boolean; wide?: boolean; more?: boolean }
export interface MenuArea { key: string; label: string; feature: string; home: string; module: string | null; action?: Action; pages: MenuPage[] }

export const MY_PAGES: MenuPage[] = [
  { href: '/home', label: 'My day', exact: true },
  { href: '/orders/tasks', label: 'My tasks' },
  { href: '/approvals', label: 'Approvals' },
  { href: '/team', label: 'My team' },
  { href: '/me', label: 'My page', exact: true },
  { href: '/me/role', label: 'My role' },
  { href: '/me/team', label: 'Thanks and celebrations' },
  { href: '/noticed', label: 'Things noticed' },
  { href: '/ideas', label: 'Ideas' },
];

export const AREAS: MenuArea[] = [
  { key: 'sales', label: 'Sales', feature: 'module_sales', home: '/sales', module: 'sales.leads', pages: [
    { href: '/sales', label: 'Sales day', module: 'sales.leads', exact: true },
    { href: '/sales/pipeline', label: 'Pipeline', module: 'sales.leads' },
    { href: '/sales/inbox', label: 'Lead inbox', module: 'sales.inbox' },
    { href: '/sales/collaborators', label: 'Collaborators', module: 'sales.leads' },
    { href: '/sales/help', label: 'Help and team', module: 'sales.leads' },
    { href: '/sales/leads/new', label: 'New enquiry', module: 'sales.leads', action: 'create', more: true },
    { href: '/sales/quotes', label: 'Quotations', module: 'sales.quotes' },
    { href: '/sales/quote-requests', label: 'Quote requests', module: 'sales.quotes' },
    { href: '/sales/presentations', label: 'Project presentations', module: 'sales.leads' },
    { href: '/sales/approvals', label: 'Approvals', module: 'sales.quotes', action: 'approve' },
    { href: '/sales/costing', label: 'Costing requests', module: 'sales.quotes' },
    { href: '/sales/visits', label: 'Visits', module: 'sales.leads' },
    { href: '/sales/tomorrow', label: "Tomorrow's plan", module: 'sales.leads' },
    { href: '/sales/kit', label: 'Sales kit', module: 'sales.leads', more: true },
    { href: '/sales/present', label: 'Show the customer', module: 'sales.leads', more: true },
    { href: '/sales/offers', label: 'Offers', module: 'sales.quotes', more: true },
    { href: '/sales/commission', label: 'Sales incentives', module: 'sales.leads', more: true },
    { href: '/sales/hints', label: 'Quote hints: are they used?', module: 'sales.leads', action: 'approve', more: true },
    { href: '/sales/why-lost', label: 'Why we lose', module: 'sales.leads', action: 'approve', more: true },
  ] },
  { key: 'orders', label: 'Orders', feature: 'module_sales', home: '/orders/all', module: 'sales.orders', pages: [
    { href: '/orders/all', label: 'All orders', module: 'sales.orders' },
    { href: '/orders', label: 'Order start-up', module: 'sales.orders', exact: true },
    { href: '/orders/payments', label: 'Payments to verify', module: 'accounts', action: 'approve' },
    { href: '/orders/documents', label: 'Documents to verify', module: 'accounts', action: 'create' },
  ] },
  { key: 'products', label: 'Products', feature: 'module_products', home: '/products', module: 'catalogue', pages: [
    { href: '/products', label: 'All products', module: 'catalogue', exact: true },
    { href: '/products/new', label: 'New product', module: 'catalogue', action: 'edit' },
    { href: '/products/approvals', label: 'To approve', module: 'catalogue', action: 'approve' },
    { href: '/products/collections', label: 'Collections and categories', module: 'catalogue', more: true },
  ] },
  { key: 'design', label: 'Design', feature: 'module_design', home: '/design', module: 'design', pages: [
    { href: '/design', label: 'Design jobs', module: 'design', exact: true },
    { href: '/design/team', label: 'Team board', module: 'design', action: 'approve' },
    { href: '/design/npd', label: 'New product ideas', module: 'design' },
  ] },
  { key: 'costing', label: 'Costing', feature: 'module_costing', home: '/costing', module: 'costing', pages: [
    { href: '/costing', label: 'Costing queue', module: 'costing', exact: true },
    { href: '/costing/sheets', label: 'Cost sheets', module: 'costing' },
    { href: '/costing/rates', label: 'Rates', module: 'costing' },
    { href: '/costing/prices', label: 'MRP changes', module: 'costing' },
    { href: '/costing/settings', label: 'Costing settings', module: 'costing' },
  ] },
  { key: 'factory', label: 'Factory', feature: 'module_production', home: '/production/floor', module: 'production', pages: [
    { href: '/production/mo', label: 'Manufacturing orders', module: 'production' , wide: true },
    { href: '/production/floor', label: 'Floor today', module: 'production' },
    { href: '/production/plan', label: 'Daily plan', module: 'production' , wide: true },
    { href: '/production/checks', label: 'Quality checks', module: 'qc' },
    { href: '/production/rework', label: 'Failed pieces', module: 'production' , wide: true },
    { href: '/production', label: 'Materials and making steps', module: 'production', exact: true , wide: true },
    { href: '/production/work-centres', label: 'Work centres', module: 'production' , wide: true, more: true },
    { href: '/production/templates', label: 'Making-step templates', module: 'production' , wide: true, more: true },
    { href: '/production/checklists', label: 'Checklists', module: 'production' , wide: true, more: true },
    { href: '/production/skills', label: 'Skills', module: 'production' , wide: true, more: true },
    { href: '/production/machines', label: 'Machines', module: 'production' , wide: true, more: true },
    { href: '/production/tablets', label: 'Tablets and badges', module: 'production' , wide: true, more: true },
  ] },
  { key: 'purchase', label: 'Purchase', feature: 'module_purchase', home: '/purchase', module: 'purchase', pages: [
    { href: '/purchase', label: 'Purchase day', module: 'purchase', exact: true },
    { href: '/purchase/requests', label: 'Items to buy', module: 'purchase' },
    { href: '/purchase/forecast', label: 'Material forecast', module: 'purchase' },
    { href: '/purchase/orders', label: 'Purchase orders', module: 'purchase' },
    { href: '/purchase/outside', label: 'Job work', module: 'purchase' },
    { href: '/purchase/quotes', label: 'Quote requests', module: 'purchase', more: true },
    { href: '/purchase/vendors', label: 'Vendors', module: 'purchase' },
    { href: '/purchase/rates', label: 'Job work rate card', module: 'purchase', more: true },
    { href: '/purchase/bills', label: 'Bills to approve', module: 'purchase', action: 'approve' },
    { href: '/purchase/scores', label: 'Vendor scores', module: 'purchase', more: true },
    { href: '/purchase/items', label: 'Stock items', module: 'purchase', more: true },
    { href: '/purchase/counts', label: 'Stock counts', module: 'inventory', more: true },
    { href: '/purchase/places', label: 'Stock places', module: 'purchase', more: true },
    { href: '/purchase/emails', label: 'Emails', module: 'purchase', more: true },
  ] },
  { key: 'stores', label: 'Stores', feature: 'module_inventory', home: '/stores', module: 'inventory', pages: [
    { href: '/stores', label: 'Deliveries due', module: 'inventory', exact: true },
    { href: '/stores/qc', label: 'Quality check', module: 'inventory' },
    { href: '/stores/issue', label: 'Give to factory', module: 'inventory' },
    { href: '/stores/outside', label: 'Send for job work', module: 'inventory', exact: true },
    { href: '/stores/outside/at-vendors', label: 'Job work at vendors', module: 'inventory' },
    { href: '/stores/coating', label: 'Coating by colour', module: 'inventory', more: true },
    { href: '/stores/transfers', label: 'Transfers', module: 'inventory', more: true },
    { href: '/stores/count', label: "Today's count", module: 'inventory' },
    { href: '/stores/stock', label: 'Stock in hand', module: 'inventory' },
  ] },
  { key: 'dispatch', label: 'Dispatch & installation', feature: 'module_dispatch', home: '/dispatch', module: 'dispatch', pages: [
    { href: '/dispatch', label: 'To pack and ship', module: 'dispatch', exact: true },
    { href: '/dispatch/on-the-way', label: 'On the way', module: 'dispatch' },
    { href: '/dispatch/containers', label: 'Export containers', module: 'dispatch', more: true },
    { href: '/dispatch/install', label: 'Installations', module: 'installation' },
    { href: '/dispatch/teams', label: 'Installation teams', module: 'installation', more: true },
    { href: '/dispatch/reports', label: 'Problems and ratings', module: 'installation' },
    { href: '/dispatch/bills', label: 'Contractor bills', module: 'installation', action: 'approve', more: true },
    { href: '/dispatch/specs', label: 'How products are packed', module: 'dispatch', more: true },
  ] },
  { key: 'accounts', label: 'Accounts', feature: 'module_accounts', home: '/accounts', module: 'accounts', pages: [
    { href: '/accounts', label: 'Accounts day', module: 'accounts', exact: true },
    { href: '/accounts/invoices', label: 'Invoices', module: 'accounts' },
    { href: '/accounts/balances', label: 'Balances to collect', module: 'accounts' },
    { href: '/orders/payments', label: 'Payments to check', module: 'accounts' },
    { href: '/accounts/bank', label: 'Bank matching', module: 'accounts' },
    { href: '/accounts/bills', label: 'Vendor bills', module: 'accounts' },
    { href: '/accounts/payables', label: 'Payments to make', module: 'accounts' },
    { href: '/accounts/vendors', label: 'Vendors', module: 'accounts', more: true },
    { href: '/accounts/credit-notes', label: 'Credit and debit notes', module: 'accounts', more: true },
    { href: '/accounts/cash', label: 'Cash closing', module: 'accounts' },
    { href: '/accounts/exports', label: 'Exports', module: 'accounts', more: true },
    { href: '/accounts/exports/ebrc', label: 'Export money and e-BRC', module: 'accounts', more: true },
    { href: '/accounts/tally', label: 'Send to Tally', module: 'accounts', more: true },
    { href: '/accounts/ca-pack', label: 'Pack for the CA', module: 'accounts', more: true },
    { href: '/accounts/emails', label: 'Emails', module: 'accounts', more: true },
  ] },
  { key: 'service', label: 'After-sales', feature: 'module_service', home: '/service', module: 'service', pages: [
    { href: '/service', label: 'Service tickets', module: 'service', exact: true },
    { href: '/service/spares', label: 'Spare parts', module: 'service' },
    { href: '/service/care', label: 'Yearly care calls', module: 'service' },
    { href: '/service/rates', label: 'Repair rates', module: 'service', more: true },
  ] },
  { key: 'marketing', label: 'Marketing', feature: 'module_marketing', home: '/marketing', module: 'marketing', pages: [
    { href: '/marketing', label: 'Campaigns and events', module: 'marketing', exact: true },
    { href: '/marketing/calendar', label: 'Post calendar', module: 'marketing' },
    { href: '/marketing/library', label: 'Photo library', module: 'marketing' },
    { href: '/marketing/broadcasts', label: 'Messages to customers', module: 'marketing' },
    { href: '/marketing/referrals', label: 'Referrals', module: 'marketing' },
    { href: '/marketing/reviews', label: 'Google reviews', module: 'marketing' },
  ] },
  { key: 'partners', label: 'Partners', feature: 'module_partners', home: '/network', module: 'partners', pages: [
    { href: '/network', label: 'Partners', module: 'partners', exact: true },
    { href: '/network/orders', label: 'Partner orders', module: 'partners' },
    { href: '/network/requests', label: 'Partner requests', module: 'partners' },
    { href: '/network/samples', label: 'Sample sets', module: 'partners', more: true },
    { href: '/network/showrooms', label: 'Our showrooms', module: 'partners' },
    { href: '/network/fees', label: 'Collaborations', module: 'partners', more: true },
    { href: '/network/emails', label: 'Emails', module: 'partners', more: true },
  ] },
  { key: 'hr', label: 'People (HR)', feature: 'module_hr', home: '/hr', module: 'hr.recruitment', pages: [
    { href: '/hr', label: 'People', module: 'hr.recruitment', exact: true },
    { href: '/hr/hiring', label: 'Hiring' },
    { href: '/hr/reviews', label: 'Reviews' },
    { href: '/hr/jd', label: 'Job descriptions', more: true },
    { href: '/hr/letters', label: 'Letters', module: 'hr.recruitment' },
    { href: '/hr/assets', label: 'Company items', more: true },
    { href: '/hr/announcements', label: 'Announcements', module: 'hr.recruitment', more: true },
    { href: '/hr/purchases', label: 'Staff purchases and incentives', module: 'hr.recruitment', more: true },
  ] },
  { key: 'office', label: 'Office', feature: 'module_office', home: '/office', module: 'office', pages: [
    { href: '/office', label: 'Filing deadlines', module: 'office', exact: true },
    { href: '/office/documents', label: 'Documents', module: 'office' },
    { href: '/office/insurance', label: 'Insurance', module: 'office' },
    { href: '/office/gate', label: 'Gate log', module: 'office', action: 'create' },
    { href: '/office/cover', label: 'Approval cover', more: true },
    { href: '/office/year-end', label: 'Year end', module: 'accounts', more: true },
  ] },
  { key: 'reports', label: 'Reports', feature: 'module_mis', home: '/mis', module: 'mis.reports', pages: [
    { href: '/mis', label: 'Overview', module: 'mis.reports', exact: true },
    { href: '/mis/sales', label: 'Sales report', module: 'mis.reports' },
    { href: '/mis/money', label: 'Money to collect', module: 'mis.reports' },
    { href: '/mis/operations', label: 'Factory and delivery', module: 'mis.reports' },
    { href: '/mis/builder', label: 'Report builder', module: 'mis.reports' },
    { href: '/mis/targets', label: 'Sales targets', module: 'mis.reports', more: true },
    { href: '/mis/brief', label: 'Morning brief', module: 'mis.reports' },
    { href: '/mis/week', label: 'Weekly pack', module: 'mis.reports', more: true },
    { href: '/mis/actions', label: 'Action points', more: true },
    { href: '/mis/scorecards', label: 'Scorecards', more: true },
  ] },
  { key: 'admin', label: 'Admin Studio', feature: 'admin_studio', home: '/studio', module: 'studio.settings', pages: [
    { href: '/studio', label: 'Overview', exact: true },
    { href: '/studio/users', label: 'Users & access', module: 'studio.users' },
    { href: '/studio/try-as', label: 'Try as a person', module: 'studio.users' },
    { href: '/studio/roles', label: 'Role templates', module: 'studio.users', more: true },
    { href: '/studio/organisation', label: 'Brands & plants', module: 'studio.settings', more: true },
    { href: '/studio/sales', label: 'Sales settings', module: 'studio.settings' },
    { href: '/studio/numbering', label: 'Document numbering', module: 'studio.settings', more: true },
    { href: '/studio/features', label: 'Feature switches', module: 'studio.settings' },
    { href: '/studio/notifications', label: 'Notifications', module: 'studio.settings', more: true },
    { href: '/studio/inbox', label: 'Inbox channels', module: 'studio.settings', more: true },
    { href: '/studio/catalogue', label: 'Catalogue & finishes', module: 'catalogue', more: true },
    { href: '/studio/connections', label: 'Connections', module: 'studio.settings', more: true },
    { href: '/studio/devices', label: 'Devices', module: 'studio.users', more: true },
    { href: '/studio/health', label: 'System health', module: 'studio.settings' },
    { href: '/studio/help', label: 'Help videos', module: 'studio.settings', more: true },
    { href: '/studio/audit', label: 'Audit trail', module: 'studio.audit', more: true },
    { href: '/studio/privacy', label: 'Forget a customer', module: 'studio.users', more: true },
    { href: '/studio/imports', label: 'Data imports', module: 'studio.settings', more: true },
    { href: '/studio/odoo-archive', label: 'Odoo archive', module: 'studio.settings', more: true },
  ] },
];

/** Quick "+ New" actions in the top bar. */
export const NEW_ACTIONS: (MenuPage & { feature: string })[] = [
  { href: '/sales/leads/new', label: 'Enquiry', module: 'sales.leads', action: 'create', feature: 'module_sales' },
  { href: '/sales/quotes/new', label: 'Quotation', module: 'sales.quotes', action: 'create', feature: 'module_sales' },
  { href: '/sales/costing/new', label: 'Costing request', module: 'sales.quotes', action: 'create', feature: 'module_sales' },
  { href: '/sales/visits', label: 'Visit booking', module: 'sales.leads', action: 'create', feature: 'module_sales' },
  { href: '/purchase/requests', label: 'Item to buy', module: 'purchase', action: 'create', feature: 'module_purchase' },
  { href: '/service', label: 'Service ticket', module: 'service', action: 'create', feature: 'module_service' },
  { href: '/hr/hiring', label: 'Job opening', module: 'hr.recruitment', action: 'create', feature: 'module_hr' },
  { href: '/ideas', label: 'Product idea', feature: '' },
];

export const isActive = (pathname: string | null, p: MenuPage) => !!pathname && (p.exact ? pathname === p.href : pathname === p.href || pathname.startsWith(p.href + '/'));

/** The area the current page belongs to: the one with the longest matching page. */
export function currentArea(pathname: string | null): string | null {
  let best: { key: string; len: number } | null = null;
  for (const a of AREAS) for (const p of a.pages) {
    if (pathname && (pathname === p.href || pathname.startsWith(p.href + '/')) && (!best || p.href.length > best.len)) best = { key: a.key, len: p.href.length };
  }
  return best?.key ?? null;
}
