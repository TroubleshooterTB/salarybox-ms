// Chapter 2 · Sales: from a new enquiry to an order released to the factory, done live on screen.
// Everything it makes is a demo record: on live it runs only while presentation mode is on, and the clean-up removes it.
const S = {}; // ids picked up while the chapter runs (quote page, customer link)
const quoteBox = (h) => h.page.locator('input[placeholder^="Type to add"]');

module.exports = { steps: [
  { pre: (h) => h.card('Sales', 'From the first hello to a booked order, in minutes', 'Chapter 2'),
    say: 'Chapter two. Sales. This is where every rupee of our business begins. Watch closely, because we are going to take a brand new customer from the very first enquiry, all the way to a booked order, live, right here on screen.' },

  { pre: (h) => h.go('/sales'),
    say: 'Every salesperson starts the day on Sales day. Follow-ups due today, new enquiries waiting for a reply, quotes about to expire, and your incentive so far. No more hunting through notebooks and WhatsApp chats.',
    do: async (h) => { await h.banner('Sales day', 'Your follow-ups, enquiries and incentive'); await h.scroll(500, 2500); await h.top(); } },

  { pre: (h) => h.go('/sales/pipeline'),
    say: 'Here is the pipeline. Every open enquiry, stage by stage, with its value. You can see at a glance what is moving, and what is stuck.',
    do: async (h) => { await h.banner('Pipeline', 'Every enquiry, stage by stage'); await h.scroll(400, 2000); } },

  { pre: (h) => h.go('/sales/leads/new'),
    say: 'Now, a new customer walks into our Baner showroom. Let us create the enquiry. Just a few quick fields.',
    do: async (h) => { await h.banner('New enquiry', 'A few quick fields, the rest later'); await h.click('Mrs.'); } },

  { say: 'Her name, her mobile number, and her city.',
    do: async (h) => {
      await h.type(h.page.getByLabel('Customer or company name'), 'Demo – Ananya Kulkarni');
      await h.type(h.page.getByLabel('Mobile'), '9000012345');
      await h.type(h.page.getByLabel('City'), 'Pune');
    } },

  { say: 'What is she interested in? A balcony swing, and a sofa set. And where did she come from? A showroom walk-in.',
    do: async (h) => {
      await h.type(h.page.getByLabel('Interested in'), 'Balcony swing and a sofa set');
      await h.select(h.page.getByLabel('Source'), { label: 'Showroom walk-in' });
    } },

  { say: 'How sure are we that she will buy? Seventy five percent. That single tap feeds our sales forecast for the whole company.',
    do: async (h) => { await h.click('75%'); await h.click('Save enquiry', 2500); } },

  { say: 'And just like that, the enquiry is saved, with its owner and its first follow-up date. Look at the closing guide on the left. It tells the salesperson exactly what to say at every stage of the deal.',
    do: async (h) => { await h.spot('Closing guide', 3500); } },

  { say: 'Every call, every visit, every WhatsApp is logged right here, with the next follow-up. Nothing is forgotten, ever.',
    do: async (h) => {
      await h.type(h.page.locator('textarea[placeholder^="What was discussed"]'), 'Loved the Cavin swing in the showroom. Wants a quote today.');
      await h.click('+3d'); await h.click(h.page.getByRole('button', { name: 'Save', exact: true }), 1500);
    } },

  { say: 'Now, the quotation. One tap on Final quote.',
    do: async (h) => { await h.click('+ Final quote', 3500); S.quote = h.page.url(); } },

  { say: 'This is our quote builder. Watch how fast it is. I just type a few letters of the product, and press enter.',
    do: async (h) => { await h.banner('Quote builder', 'Type a few letters, press Enter'); await h.type(quoteBox(h), 'cavin swing', 900); await quoteBox(h).press('Enter'); await h.sleep(2200); } },

  { say: 'The full description, the materials, the sizes and the price come straight from our catalogue. No typing, no mistakes.',
    do: async (h) => { await h.spot('SIZE IN MM', 3000); } },

  { say: 'Let us add the centre table, and two high back chairs.',
    do: async (h) => {
      await h.type(quoteBox(h), 'cavin center table', 800); await quoteBox(h).press('Enter'); await h.sleep(1800);
      await h.type(quoteBox(h), 'yogi high back 2', 800); await quoteBox(h).press('Enter'); await h.sleep(1800);
    } },

  { say: 'On the right, the quote check is watching everything we do. Wrong size, missing material, a price that does not look right? It warns us before the customer ever sees it.',
    do: async (h) => { await h.spot('Quote check', 3500); } },

  { say: 'And here is something powerful. The system has studied every quote we have won in the last year, and it tells us the discount that usually wins. One tap, and it is applied to every item.',
    do: async (h) => { await h.spot('Usual winning discount', 2500); await h.click(h.page.getByRole('button', { name: /^Put \d+% on every item/ }), 1200); } },

  { say: 'The summary shows the total, the discount, and the booking advance. And your own discount limit. Go above it, and the quote goes for approval automatically.',
    do: async (h) => { await h.page.keyboard.press('Control+s'); await h.sleep(1500); await h.spot('Summary', 3500); } },

  { say: 'Time to send it. Press Send to the customer.',
    do: async (h) => { await h.click('Send to the customer', 2500); } },

  { say: 'The WhatsApp message is ready, in English or Marathi, with a personal link to her quotation. The salesperson sends it from their own WhatsApp, and the system logs it on the enquiry.',
    do: async (h) => {
      const href = await h.page.getByRole('link', { name: 'Open WhatsApp' }).getAttribute('href');
      S.link = decodeURIComponent(href).match(/\/s\/[a-z0-9]+/)[0];
      await h.spot('Open WhatsApp', 3000);
    } },

  { pre: (h) => h.go(S.link, 2000),
    say: 'And this is exactly what the customer sees on her phone. Beautiful product photos, her sizes, her prices, and the payment terms. She can save it as a PDF, and the salesperson is told the moment she opens it.',
    do: async (h) => { await h.scroll(900, 4000); await h.scroll(900, 3000); } },

  { pre: (h) => h.go(S.quote.replace(/^https?:\/\/[^/]+/, ''), 2500),
    say: 'She loves it, and she pays the advance. Back on the quote, we press Book order.',
    do: async (h) => { await h.click('Book order', 4000); } },

  { say: 'The quote becomes an order. Before the factory starts, every order passes four start-up checks. The advance. The customer purchase order or signed quote. The materials approved by the customer. And the site details.',
    do: async (h) => { await h.banner('Order start-up checks', 'Nothing starts until these are green'); await h.spot('Advance', 2500); } },

  { say: 'Let us record her advance. U P I, the amount is already filled in, and the U P I reference.',
    do: async (h) => {
      await h.click('+ Record a payment', 1000);
      await h.type(h.page.getByLabel('UTR / UPI reference'), 'DEMO-UPI-0001');
      await h.click('Save payment', 2500);
    } },

  { say: 'Green tick. When a salesperson records a payment, Accounts verifies it before it counts. Now the site details. Address, pincode, when the site is ready, and whether we install.',
    do: async (h) => {
      await h.clickText(h.page.locator('h2:text-is("Site details")'), 800);
      await h.type(h.page.getByLabel('Site address'), 'Flat 1202, Demo Heights, Baner');
      await h.type(h.page.getByLabel('Pincode'), '411045');
      await h.page.getByLabel('Site ready by').fill('2027-01-20');
      await h.select(h.page.getByLabel('Installation by us?'), 'true');
      await h.type(h.page.getByLabel('Access'), '12th floor, big lift');
      await h.click('Save site details', 2000);
    } },

  { say: 'The signed quote comes tomorrow, so the General Manager releases the order now, with a reason. Every override is recorded, with who did it and why.',
    do: async (h) => {
      await h.type(h.page.locator('input[placeholder^="Reason (GM/MD override"]'), 'Signed quote comes tomorrow; start the factory now');
      await h.click('Release with checks open', 4000);
    } },

  { say: 'And look at that. The moment it is released, the factory order is created by itself. Start-up tasks go to every department: design, purchase, production, dispatch. Each one knows exactly what to do, and by when.',
    do: async (h) => { await h.spot('Order start-up tasks', 3500); await h.spot('Factory order', 2500); } },

  { say: 'From a walk-in customer to an order in the factory, in a few minutes. That is the power of Minimal Stroke O S. Sell more, sell faster, and never lose a customer again.',
    do: async (h) => { await h.top(); } },
]};
