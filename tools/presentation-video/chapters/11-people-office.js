// Chapter 11 · People and office.
const { tour, card } = require('./_tour');

module.exports = { steps: [
  card('People and office', 'Hiring, reviews, letters, deadlines, documents and insurance', 'Chapter 11',
    'Chapter eleven. People and office. Because a company is its people. And the office work that keeps us legal, insured and on time.'),
  tour('/hr', 'People', 'Joining, leaving, probation and company items', 'People. Joining and leaving checklists, probations ending soon, and who still holds company items. Salaries and attendance stay in SalaryBox, exactly as today.'),
  tour('/hr/hiring', 'Hiring', 'From request to joining', 'Hiring. Requests to hire, candidates from first call to joining, interviews with feedback, and offers. Every salary in an offer is approved by the General Manager or M D.'),
  tour('/hr/reviews', 'Reviews', 'Quarterly and yearly', 'Reviews. Quarterly and yearly. The person writes a note, the manager rates one to five, and the General Manager or M D approve the yearly increment.'),
  tour('/hr/promotions', 'Ready for promotion', 'Everyone checked against the rule', 'Ready for promotion. Everyone checked against the promotion rule. The rule only points people out; the decision stays with management.'),
  tour('/hr/jd', 'Job descriptions', 'Signed by the person, leader, GM and MD', 'Job descriptions. Each role’s duties and targets, signed in order by the person, their team leader, the General Manager and the M D.'),
  tour('/hr/letters', 'Letters', 'Salary, experience, relieving, increment', 'Letters. Salary certificates, experience, relieving, confirmation and increment letters, numbered and printed on our letterhead.'),
  tour('/hr/assets', 'Company items', 'Who holds what', 'Company items. Phones, laptops, tablets and tools: who has what. The person confirms receipt in the app, and nobody leaves with company property.'),
  tour('/hr/announcements', 'Announcements', 'With read receipts', 'Announcements. Tell everyone, or chosen departments. Each person gets an alert and a card on My page until they read it.'),
  tour('/hr/purchases', 'Staff purchases and incentives', 'Staff price and monthly incentives', 'Staff purchases at the staff price, within a yearly limit, and monthly incentives from approved scorecards.'),
  tour('/office', 'Deadlines', 'GST, TDS, PF, ESI, ROC, licences', 'Office. Every filing and payment deadline: G S T, T D S, P F, E S I, R O C and licences. Each has an owner, reminded seven, three and one day before.'),
  tour('/office/documents', 'Documents', 'Leases, licences, agreements', 'Documents. Leases, licences, agreements and service contracts, with renewal reminders thirty, fifteen and seven days before.'),
  tour('/office/insurance', 'Insurance', 'Policies, cover check and claims', 'Insurance. Every policy with its renewal, a check that our stock is fully covered, and claims from the first report to the money received.'),
  tour('/office/gate', 'Gate log', 'Who and what came in and went out', 'The gate log. Who and what came in and went out of the factory gate. Items that must come back are tracked until they return.'),
  tour('/office/cover', 'Approval cover', 'A deputy approves while you are away', 'Approval cover. While you are on leave, your deputy approves for you, on those days only, and never with more rights than you have. Work never stops.'),
  tour('/office/year-end', 'Year end', 'The closing checklist', 'And year end. The closing checklist for the financial year. Once it is ticked and the C A has signed off, the year is locked.'),
]};
