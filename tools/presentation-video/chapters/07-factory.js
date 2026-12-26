// Chapter 7 · The factory.
const { tour, card } = require('./_tour');

module.exports = { steps: [
  card('The factory', 'Plan the day, follow every piece, check every step, learn real times', 'Chapter 7',
    'Chapter seven. The factory. This is where our furniture is born. And now, for the first time, we can see every single piece, at every step, live.'),
  tour('/production/mo', 'Manufacturing orders', 'Made automatically when an order is released', 'Manufacturing orders. The factory’s order for each customer order, made automatically the moment an order is released. Clear the questions, check the materials, and print the factory sheet with a box for every step.',
    { do: async (h) => { const a = h.page.locator('main a[href^="/production/mo/"]').first(); if (await a.count()) { await a.click(); await h.sleep(3000); await h.scroll(600, 3000); } } }),
  tour('/production', 'Materials and making steps', 'Drafted from the cost sheet and finishes', 'Materials and making steps. Every order gets a draft materials list and making steps for each piece, worked out from its cost sheet and the finishes the customer chose. The production engineer checks and locks it.'),
  tour('/production/floor', 'Floor today', 'Each work centre, late cards first', 'Floor today. Each work centre: late cards first, then what is being made, then what is ready. It refreshes every minute.'),
  tour('/production/plan', 'Daily plan', 'People, hours and planned work per work centre', 'The daily plan. Who is at work in each work centre, the hours they have, and the work planned. Worked out from SalaryBox attendance and leave. If welding is short of people today, we know at nine in the morning, not at six in the evening.'),
  tour('/production/cutting', 'Cutting plans', 'Pieces laid onto bars with the least waste', 'Cutting plans. Aluminium and steel pieces laid onto bars with the least waste, allowing for the saw cut and the ends. Less scrap, more profit.'),
  tour('/production/checks', 'Quality checks', 'Every piece checked before the next step', 'Quality checks. Finished pieces are checked before they move to the next step, with a checklist and photos. Failed pieces go to the Factory Manager.'),
  tour('/production/rework', 'Failed pieces', 'Make again, scrap, or use as is', 'Failed pieces. The Factory Manager decides: make it again, scrap it, or use it as it is. Every decision is recorded, and we see our top causes of failure.'),
  tour('/production/work-centres', 'Work centres', 'Processes in the order they happen', 'Work centres. Every process in the order it happens, in-house or with a vendor. When we bring a process in-house, it is one switch here.'),
  tour('/production/templates', 'Making-step templates', 'Steps for swings, tables, seating…', 'Making-step templates for each kind of product: a swing, a table with a top, seating with weaving. The right steps are picked automatically.'),
  tour('/production/checklists', 'Checklists', 'What each quality check looks at', 'Checklists. What the quality check looks at in every work centre: cutting, welding, weaving, rope making, cushions, assembly, fitting and packing.'),
  tour('/production/times', 'Standard times', 'Minutes per piece, learned from the floor', 'Standard times. Minutes per piece, learned from the real start and finish records on the floor. After five jobs, the system suggests the real time. Our promised dates get more accurate every week.'),
  tour('/production/skills', 'Skills', 'Who can work where, and how well', 'Skills. Who can work in which work centre, and how well: trainee, skilled or expert. The tablet warns when someone untrained starts a job.'),
  tour('/production/machines', 'Machines', 'Service plans and breakdowns', 'Machines. Every machine, its service plan, and its breakdowns. A machine that is down reduces that work centre’s hours in today’s plan automatically.'),
  tour('/production/tablets', 'Tablets and badges', 'A shared tablet at each work centre', 'And tablets and badges. A shared tablet at each work centre. Workers scan their badge, see their jobs, and tap start and finish, in Hindi, Marathi or English. No paper job cards. No guessing.'),
]};
