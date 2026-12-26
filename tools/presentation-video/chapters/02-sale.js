// Chapter 2 · One sale, start to finish: enquiry, selection quote with options and finishes, the printed quote, the
// final quote, the customer's link, the order, the advance and the release. Every record it makes is a demo record:
// on live it runs only while presentation mode is on, and the clean-up removes it all.
const qb = (h) => h.page.locator('input[placeholder^="Type to add"]');
// on live the product search takes a moment: wait for it, and press Enter again until the item is really added
const itemCount = async (h) => Number(((await h.page.getByText(/^Items \(\d+\)/).first().textContent().catch(() => '')) || '').match(/\d+/)?.[0] || 0);
const add = async (h, text) => {
  const before = await itemCount(h);
  await h.type(qb(h), text, 700); await h.sleep(2500);
  for (let i = 0; i < 6; i++) { await qb(h).press('Enter'); await h.sleep(2000); if ((await itemCount(h)) > before) return; }
};
const rel = (u) => u.replace(/^https?:\/\/[^/]+/, '');

module.exports = { steps: [
  { pre: (h) => h.card('One sale, start to finish', 'A new customer walks in. Watch her journey to a booked order, live.', 'Chapter 2'),
    say: 'Chapter two. One sale, start to finish. This is where every rupee of our business begins. A new customer has just walked into our Baner showroom. We are going to take her from hello, all the way to an order in the factory. Live. Every single click.' },

  // ---------- the enquiry ----------
  { pre: (h) => h.go('/sales/leads/new'),
    say: 'First, the enquiry. The form asks only what matters. If she hands us a visiting card, we can scan it, and the details fill in by themselves. If she sent a WhatsApp, we can paste it, or simply speak it.',
    do: async (h) => { await h.banner('New enquiry', 'Scan a card, paste a message, or type'); await h.spot('Scan a visiting card', 2200); await h.spot('Paste a message or speak it', 2200); } },

  { say: 'She is Mrs. Ananya Kulkarni. Her mobile number, and her city, Pune.',
    do: async (h) => {
      await h.click('Mrs.');
      await h.type(h.page.getByLabel('Customer or company name'), 'Demo – Ananya Kulkarni');
      await h.type(h.page.getByLabel('Mobile'), '9000012345');
      await h.type(h.page.getByLabel('City'), 'Pune');
    } },

  { say: 'She wants a balcony swing and a centre table. The segment is showroom, and she came in as a walk-in. The first follow-up date is set for us automatically.',
    do: async (h) => {
      await h.type(h.page.getByLabel('Interested in'), 'Balcony swing and a centre table');
      await h.select(h.page.getByLabel('Source'), { label: 'Showroom walk-in' });
      await h.point(h.page.getByLabel('First follow-up'), 800);
    } },

  { say: 'If an architect or a designer brought her to us, we link them here, so they get the credit and their loyalty points. And how sure are we that she will buy? Seventy five percent. That tap feeds the company sales forecast.',
    do: async (h) => { await h.point(h.page.locator('input[placeholder="Search by name"]'), 1200); await h.click('75%'); } },

  { say: 'Save. If the same mobile number was already with another salesperson, the system would warn us right now, so two people never chase the same customer.',
    do: async (h) => { await h.click('Save enquiry', 3000); h.state.lead = rel(h.page.url()); } },

  { say: 'Here is her enquiry page. At the top, the stages. New, qualified, site visit, quote sent, negotiation, won. And the next step, always written in plain words.',
    do: async (h) => { await h.banner('The enquiry page', 'Everything about one customer'); await h.spot('Next step', 3000); } },

  { say: 'The closing guide tells the salesperson exactly what to say right now, and gives scripts for every situation. A quote just sent. A price discussion. A customer who has gone quiet.',
    do: async (h) => { await h.spot('Closing guide', 3500); } },

  { say: 'Every call, WhatsApp, visit and meeting is logged here. You can even speak it, in English, Hindi or Marathi. And every log needs the next follow-up date, so nobody is ever forgotten.',
    do: async (h) => {
      await h.type(h.page.locator('textarea[placeholder^="What was discussed"]'), 'Loved the Cavin swing on display. Also likes the Daizen. Wants options today.');
      await h.click('+3d'); await h.click(h.page.getByRole('button', { name: 'Save', exact: true }), 1500);
    } },

  { say: 'On the right, her contact, the forecast, the architect, the site, and every quote. From here we can send a catalogue, our visiting card, or book a site visit with the address. And if we need the team, the discussion box lets us tag a colleague.',
    do: async (h) => { await h.spot('Send and book', 3000); await h.spot('Team discussion', 2500); } },

  // ---------- selection quote with options ----------
  { say: 'She cannot decide between two swings. So we make a selection quote. A selection quote shows options side by side, without a grand total.',
    do: async (h) => { await h.click('+ Selection quote', 3500); h.state.selection = rel(h.page.url()); } },

  { say: 'Our quote builder. Type a few letters, press enter. Option A, the Cavin swing.',
    do: async (h) => { await h.banner('Selection quote', 'Options side by side, no total'); await add(h, 'cavin swing'); } },

  { say: 'Now Option B. The Daizen swing.',
    do: async (h) => {
      const opt = h.page.locator('select:has(option:text("+ New option…"))').first();
      await h.select(opt, 'Option B'); await add(h, 'daizen swing');
    } },

  { say: 'And the centre table, which she wants with either swing.',
    do: async (h) => { await add(h, 'cavin center table'); await h.page.keyboard.press('Control+s'); await h.sleep(2000); } },

  { say: 'Look at each item. The full description and materials come straight from the catalogue, and they cannot be edited by mistake. The size boxes show the catalogue size. If the customer wants a different size, we change it here, and the system prices the new size by itself, and asks for a reason if it changes a lot.',
    do: async (h) => { await h.spot(h.page.getByText('SIZE IN MM').first(), 3500); await h.spot('Sizes made before', 2500); } },

  // ---------- finishes ----------
  { say: 'Now the most important part for our customers. The finishes. We open Materials on the Cavin swing, and add a finish choice.',
    do: async (h) => {
      await h.click(h.page.getByRole('button', { name: 'Materials', exact: true }).first(), 900);
      const sel = h.page.locator('select:has(option:text("+ Another material…"))');
      if (!(await sel.count())) await h.click(h.page.getByRole('button', { name: '+ Finish choice' }).first(), 1000);
    } },

  { say: 'Every finish slot of the product is here. Base fabric, back fabric, piping, five pillows, wicker or rope, the weaving pattern, the powder coating, wood, polish, stone and glass. Let us choose the cushion fabric. The swatch library opens, with real photos of every fabric.',
    do: async (h) => { await h.swatch('base_fabric_1', 'meteor'); } },

  { say: 'The wicker. We search by name, code or maker, and pick it.',
    do: async (h) => { await h.swatch('wicker_rope_1', 'java'); } },

  { say: 'And the powder coating colour for the frame.',
    do: async (h) => { await h.swatch('powder_coat', 'birch'); } },

  { say: 'This finish choice is for one piece. If she wanted two swings in different colours, we simply add a second finish choice with its own quantity. Each one goes separately to purchase, to the stores, and to the factory floor. We can save a favourite combination, or copy the same finishes onto all other items in one tap.',
    do: async (h) => { await h.spot('Finish choice 1', 3500); await h.spot('Same finishes on all other items', 2500); } },

  { say: 'And the customisation note, for anything special on this quote only. Two extra back pillows. The placement, her balcony.',
    do: async (h) => {
      await h.type(h.page.locator('input[placeholder^="Customisation for this quote only"]').first(), 'Two extra back pillows');
      await h.type(h.page.locator('input[placeholder^="Placement"]').first(), 'Balcony');
      await h.page.keyboard.press('Control+s'); await h.sleep(2500);
    } },

  { say: 'Below the items, we can add a custom item that is not in our catalogue, a section heading, or a note. We can even add items from a photo the customer sends, or just say the items out loud. And here, files on this quote: photos, drawings, the customer purchase order.',
    do: async (h) => { await h.spot('From a photo', 2200); await h.spot('Say the items', 2200); await h.spot('Files on this quote', 2200); } },

  // ---------- the printed quote ----------
  { say: 'Let us see how the quote looks on paper. Print, or save as PDF.',
    do: async (h) => { await h.spot(h.page.getByRole('link', { name: 'Print / PDF' }).first(), 1500); await h.go(h.state.selection + '/print', 3500); } },

  { say: 'This is our printed quotation. Our brand, the customer, the quote number, the date, how long it is valid, and who prepared it. Every item with its picture, the full specification, the size, the M R P, the discount, and the price. The customer phone and email are never printed.',
    do: async (h) => { await h.banner('The printed quote', 'Ready to send as a PDF'); await h.scroll(700, 5000); } },

  { say: 'For a selection quote, the options are shown clearly as Option A and Option B. Then the terms. Validity, G S T, payment, lead time, transit damage, warranty. All written from the quote itself, so the terms can never contradict the price.',
    do: async (h) => { await h.scroll(900, 5000); } },

  { say: 'And then, the finish choice pages. One page for each item, showing every fabric, wicker and colour she chose, with the swatch photos. This is the page the customer signs, so there are no surprises when the furniture arrives.',
    do: async (h) => { await h.scroll(1400, 6000); await h.scroll(1400, 4000); } },

  // ---------- selection to primary ----------
  { pre: (h) => h.go(h.state.selection, 2500),
    say: 'She has decided. The Cavin swing, with the centre table. On the selection quote, we tick the items she chose, and create the primary quote. No retyping, ever.',
    do: async (h) => {
      await h.click('Selection → Primary quote', 1500);
      const boxes = h.page.getByLabel('Customer chose this');
      const n = await boxes.count();
      // items: Cavin (A), Daizen (B), table: tick the first and the last
      for (const i of [0, n - 1]) { await h.point(boxes.nth(i), 300); await boxes.nth(i).check(); await h.sleep(500); }
    } },

  { say: 'Create primary.',
    do: async (h) => { await h.click(h.page.getByRole('button', { name: /^Create Primary/ }), 4000); h.state.quote = rel(h.page.url()); } },

  { say: 'Here is the primary quote, with the finishes carried over. Now, the discount. The system has studied every quote we won in the last year, and tells us the discount that usually wins. One tap applies it to every item.',
    do: async (h) => { await h.banner('Primary quote', 'The final price for the customer'); await h.spot('Usual winning discount', 2500); await h.click(h.page.getByRole('button', { name: /^Put \d+% on every item/ }), 1200); } },

  { say: 'If she has a budget, type it in, and the system shows how to fit the quote to it. The quote check is watching everything: sizes, prices, materials, terms. And the summary shows the total, the discount, the advance, and your own discount limit. Above it, the quote goes for approval automatically, and the manager approves in one tap.',
    do: async (h) => {
      await h.type(h.page.locator('input[placeholder^="Customer\'s budget"]'), '95000', 1500);
      await h.page.keyboard.press('Control+s'); await h.sleep(1500);
      await h.spot('Quote check', 2500); await h.spot('Summary', 2500);
    } },

  { say: 'Payment terms are picked from fixed choices. Fifty percent advance is usual for the showroom. Anything unusual needs the Sales Head. And how long the quote is valid.',
    do: async (h) => { await h.spot('Payment terms', 3500); } },

  { say: 'Now we send it. One tap on Send to the customer.',
    do: async (h) => { await h.click('Send to the customer', 2500); } },

  { say: 'The WhatsApp message is written for us, in English or Marathi, with her own link to the quotation. The salesperson sends it from their own WhatsApp, and it is logged on the enquiry.',
    do: async (h) => {
      const href = await h.page.getByRole('link', { name: 'Open WhatsApp' }).getAttribute('href', { timeout: 8000 }).catch(() => '');
      let m = decodeURIComponent(href || '').match(/\/s\/[A-Za-z0-9_-]+/);
      if (!m) { // the message may not carry the link: take it from "Copy the link"
        await h.page.context().grantPermissions(['clipboard-read', 'clipboard-write']);
        await h.page.getByRole('button', { name: /Copy the link|Copied/ }).first().click({ timeout: 8000 });
        m = String(await h.page.evaluate(() => navigator.clipboard.readText())).match(/\/s\/[A-Za-z0-9_-]+/);
      }
      h.state.link = m[0];
      await h.spot('Open WhatsApp', 3000);
    } },

  { pre: (h) => h.go(h.state.link, 2000),
    say: 'And this is what she sees on her phone. Her items with photos, her sizes, her finishes, the price, and the payment terms. She can save it as a PDF. And the moment she opens it, the salesperson gets an alert, and the enquiry gets warmer.',
    do: async (h) => { await h.scroll(900, 4500); await h.scroll(900, 3500); } },
  { say: 'Because she asked for changes, extra pillows, she approves the final sizes and details right here, with her name as her signature. No order can be booked until the customer has approved exactly what we will make. No more disputes at delivery.',
    do: async (h) => {
      const name = h.page.getByLabel('Your name (as a signature)');
      if (await name.count()) { await h.type(name, 'Ananya Kulkarni'); await h.click('I approve these sizes and details', 2500); }
    } },

  { pre: (h) => h.go(h.state.quote, 2500),
    say: 'And for a big project, one more click. Make a presentation. The quote becomes a full-screen presentation for the TV, with every item, its photo and its finishes, area by area, and options side by side. Ready to show the customer, or send her a link.',
    do: async (h) => { await h.click('Make a presentation', 4500); await h.banner('One click: a presentation', 'From the quotation, ready for the TV'); await h.scroll(500, 3000); } },

  // ---------- the order ----------
  { pre: (h) => h.go(h.state.quote, 2500),
    say: 'She says yes, and pays the advance. Back on the quote, we press Book order.',
    do: async (h) => { await h.click('Book order', 4000); h.state.order = rel(h.page.url()); } },

  { say: 'The quote becomes an order, with its own number. Before the factory starts, every order passes four start-up checks. The advance. The customer purchase order or signed quote. The materials approved by the customer. And the site details.',
    do: async (h) => { await h.banner('Order start-up checks', 'Nothing starts until these are green'); await h.scroll(300, 1500); } },

  { say: 'Her advance came by U P I. The amount is filled in, we add the U P I reference, and a screenshot if we have one.',
    do: async (h) => {
      await h.click('+ Record a payment', 1000);
      await h.type(h.page.getByLabel('UTR / UPI reference'), 'DEMO-UPI-0001');
      await h.click('Save payment', 2500);
    } },

  { say: 'Done. When a salesperson records a payment, Accounts checks it against the bank before it counts. Next, the site. Address, pincode, when the site is ready, whether we install, and the access. Twelfth floor, big lift.',
    do: async (h) => {
      await h.clickText(h.page.locator('h2:text-is("Site details")'), 800);
      await h.type(h.page.getByLabel('Site address'), 'Flat 1202, Demo Heights, Baner');
      await h.type(h.page.getByLabel('Pincode'), '411045');
      await h.page.getByLabel('Site ready by').fill('2027-01-20');
      await h.select(h.page.getByLabel('Installation by us?'), 'true');
      await h.type(h.page.getByLabel('Access'), '12th floor, big lift');
      await h.click('Save site details', 2000);
    } },

  { say: 'The materials approval. The customer approves her finish choices by WhatsApp, email, a signed sheet, or in person, and we keep the proof. And the signed quote or purchase order is uploaded here for Admin to verify.',
    do: async (h) => { await h.spot('Materials approved by the customer', 3000); await h.spot('Client PO or signed quote', 2500); } },

  { say: 'Her signed quote comes tomorrow, so the General Manager releases the order now, with a reason. Every override is recorded: who did it, when, and why.',
    do: async (h) => {
      await h.type(h.page.locator('input[placeholder^="Reason (GM/MD override"]'), 'Signed quote comes tomorrow; start the factory now');
      await h.click('Release with checks open', 4000);
    } },

  { say: 'And look. The moment it is released, the factory order is created by itself, with its materials list and making steps. Start-up tasks go to purchase, production, stores and dispatch, each with an owner and a due date.',
    do: async (h) => { await h.spot('Order start-up tasks', 3500); await h.spot(h.page.getByRole('link', { name: 'Factory order' }), 2500); } },

  { say: 'From a walk-in customer to an order in the factory, in minutes. Every detail captured once, and never typed again. That is Minimal Stroke O S.',
    do: async (h) => { await h.top(); } },
]};
