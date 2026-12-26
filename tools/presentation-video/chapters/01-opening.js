// Chapter 1 · Welcome: what Minimal Stroke OS is, and the screens every person uses every day.
const { tour, card } = require('./_tour');

module.exports = { steps: [
  card('Minimal Stroke OS', 'One platform. Every team. Every order. From the first hello to the last screw.', 'Welcome',
    'Good morning, team! Today you are going to see something big. Something we built for every single one of you. Every enquiry, every quote, every order, every piece we make, from the first phone call to the final installation, now lives in one place. This is Minimal Stroke O S.'),
  card('Why we built it', 'No more Excel sheets, paper forms, lost WhatsApps and chasing people', 'Welcome',
    'Think about how we worked until now. Enquiries in notebooks. Quotes in Odoo. Costing in Excel. Factory updates on the phone. Payments checked by memory. Hours lost every day, just looking for information. Not any more. Minimal Stroke O S joins sales, design, costing, purchase, stores, factory, dispatch, accounts, after-sales, marketing, partners, H R and reports. One login. One truth.'),
  card('What you will see', 'Live demos on our real system, with a demo customer that is removed afterwards', 'Welcome',
    'In the next hour, you will see everything, live, on our real system. We will create a demo customer, make a quote, book an order, and follow it through the company. Sit back, and watch what your work is going to look like from today.'),

  tour('/home', 'My day', 'Everything waiting for you today', 'Everyone starts on My day. It greets you, tells you how many things need you today, and puts them in order, most urgent first. Your attendance, your leave, approvals waiting for you, and celebrations this week.',
    { spots: ['Needs you now'] }),
  tour('/home', 'Your work areas', 'Only the areas your role can open', 'Below, your work areas. Each tile shows the live count of what is waiting. You only see the areas your role is allowed to open. A salesperson sees sales. The factory sees the factory. The General Manager sees everything.',
    { spots: ['Your work areas'], scroll: 700 }),
  { say: 'On the left, the menu, with every area of the company. At the top, search anything. A customer name, a phone number, an order number, a product. And Create new, to start an enquiry, a quote, a costing request, a service ticket or an idea, from anywhere.',
    do: async (h) => { await h.top(); await h.spot(h.page.getByPlaceholder('Search anything…').first(), 2500); await h.spot(h.page.getByRole('button', { name: 'Create new' }).first(), 2500); } },
  { say: 'At the bottom of every screen: your alerts, what is new in the app, a button to report a problem with a screenshot, and Ask the E R P, where you simply type a question in plain words, and the system answers from the data you are allowed to see.',
    do: async (h) => { for (const t of ['Alerts', "What's new", 'Report a problem', 'Ask the ERP']) await h.spot(h.page.getByRole('button', { name: t }).first(), 1800).catch(() => {}); } },

  tour('/orders/tasks', 'My tasks', 'Your start-up work for each order', 'My tasks. When an order starts, every department gets its tasks automatically. You mark each one done, and Operations sees the order move. No more calling to ask, has this been done?'),
  tour('/approvals', 'Approvals', 'Every decision waiting for you, from every area', 'Approvals. Every decision waiting for you, from every area of the company, in one list. Discounts, purchase orders, bills, prices, leave. On a phone, just swipe right to approve.'),
  tour('/team', 'My team', 'Who is in today, and whose work is late', 'My team. For every manager. Who reports to you, who is in today, and whose work is running late. Lead your team with facts, not feelings.'),
  tour('/me', 'My page', 'Payslips, leave, claims, letters and more', 'My page. Your own corner of the system. Payslips and leave, expense claims with a photo of the bill, your letters, the company items you hold, staff purchases at the staff price, your path to promotion, and your job description.',
    { scroll: 900 }),
  tour('/me/role', 'My role', 'What your job is, and how it is measured', 'My role. Exactly what your job is for. What you do every day, every week, every month and every quarter. How your work is measured, what you may approve, and where you fit in the journey of an order.',
    { scroll: 900 }),
  tour('/me/training', 'My training', 'Short videos and how-tos for your role', 'My training. Short videos and how-tos for your role. Tick each one when you are done. Managers can see who has finished their training.'),
  tour('/me/team', 'Thanks and celebrations', 'Say thank you, and never miss a birthday', 'Thanks and celebrations. Thank a colleague for something great they did, and it shows on the thank-you wall for everyone. And you will never miss a birthday or a work anniversary again.'),
  tour('/noticed', 'Things noticed', 'Write it down once, it reaches the right person', 'Things noticed. See a problem? A leaking roof, a broken tool, a customer complaint in the showroom? Write it down once. It goes to the person who looks after it, with a time to fix it, and you see it being handled.'),
  tour('/ideas', 'Ideas', 'Your idea for a new product goes to the Design Lead', 'Ideas. Every one of you can suggest a new product. Seen something customers keep asking for? Add a photo or a sketch, and it goes straight to the Design Lead. Your idea could be our next best seller.'),
  tour('/team/usage', 'OS use by the team', 'Who uses the system, and which screens', 'OS use by the team. Management can see how much each person uses the system, and which screens. Only screens opened are counted, never what you type.'),
  tour('/team/training', 'Training library', 'Videos and how-tos for every role', 'And the training library, where H R adds videos and how-tos for every role. In fact, this very film will be in it.'),
]};
