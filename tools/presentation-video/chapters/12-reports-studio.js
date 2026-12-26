// Chapter 12 · Reports and Admin Studio, then the close.
const { tour, card } = require('./_tour');

module.exports = { steps: [
  card('Reports and control', 'Every number from real work. Every setting in one place.', 'Chapter 12',
    'Chapter twelve. Reports and control. Every number in these reports comes from the work you record. Nobody types a report ever again.'),
  tour('/mis', 'Overview', 'How the company is doing today', 'The overview, for the M D and General Manager. Bookings for twelve months, orders in hand by stage, cash, the sales pipeline, the factory, and what needs attention, with the reason.', { scroll: 900 }),
  tour('/mis/sales', 'Sales report', 'Bookings, quotes and win rate', 'The sales report. Bookings, quotes and win rate for any period, by salesperson, segment, brand and enquiry source. Click any number to see the quotes behind it.', { scroll: 900 }),
  tour('/mis/money', 'Money to collect', 'What customers owe, and for how long', 'Money to collect. What customers still owe, by how long ago we invoiced, advances not yet received, and what we owe vendors.'),
  tour('/mis/operations', 'Factory and delivery', 'On time, passing checks, reaching customers', 'Factory and delivery. Is work finishing on time, passing its checks, and reaching customers when promised? Stock, buying and after-sales too.', { scroll: 900 }),
  tour('/mis/builder', 'Report builder', 'Make your own report', 'The report builder. Make your own report from any list you can see. Choose the rows, group them, get a chart. Save it, share it, or have it emailed every week.'),
  tour('/mis/targets', 'Sales targets', 'Company target, shared per person', 'Sales targets. The General Manager sets the company target; the Sales Head shares it out per person. Everyone sees their progress live.'),
  tour('/mis/brief', 'Morning brief', 'Every morning to the GM and MD', 'The morning brief, sent to the General Manager and M D every morning: yesterday, cash, pipeline, factory, and what needs attention.'),
  tour('/mis/week', 'Weekly pack', 'Every Monday', 'The weekly pack, every Monday. Last week against target, the flags, and the action points from the review meeting.'),
  tour('/mis/scorecards', 'Scorecards', 'Each person’s month, from the system', 'Scorecards. How each person did in the month: their figures from the system against target, and their manager’s rating. Fair, clear and based on facts.'),
  tour('/studio', 'Admin Studio', 'Settings, people and access', 'And finally, Admin Studio. Settings, people and access for the whole system. Every change here is recorded in the audit trail.'),
  tour('/studio/users', 'Users and access', 'Who can open what', 'Users and access. Who has which role, and what each person can open. Logins stay in SalaryBox, so nobody needs a new password.'),
  tour('/studio/roles', 'Role templates', 'What each role can do', 'Role templates. What each role can do, module by module, taken from your signed job descriptions.'),
  tour('/studio/sales', 'Sales settings', 'What quotes print, and who can give what discount', 'Sales settings. What quotes print, who can give how much discount, and the lists salespeople choose from.'),
  tour('/studio/notifications', 'Notifications', 'Who hears about what', 'Notifications. Decide who hears about what, and how. Quiet hours at night, and a twice-daily summary for those who prefer it.'),
  tour('/studio/devices', 'Devices', 'Approved phones and computers', 'Devices. Every phone, tablet and computer that uses the system. A lost phone is blocked in one tap.'),
  tour('/studio/audit', 'Audit trail', 'Every change, before and after', 'The audit trail. Every change to settings and access, with before and after values. It cannot be edited or deleted.'),
  card('One company. One system. One team.', 'Minimal Stroke OS — built for every one of you', 'Thank you',
    'That was Minimal Stroke O S. From the first hello to the last screw. Sales, design, costing, purchase, stores, factory, dispatch, accounts, after-sales, marketing, partners, people and reports. One company, one system, one team. Learn it, use it every day, and tell us what would make it better, with the Report a problem button on every screen. Let’s build something great together. Thank you!'),
]};
