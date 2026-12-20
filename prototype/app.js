// Minimal Stroke OS — clickable design prototype (static; no backend).
{
const $ = s => document.querySelector(s);
const esc = s => String(s).replace(/[&<>"']/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const inr = n => '₹' + Math.round(n).toLocaleString('en-IN');
const lakh = n => '₹' + (n / 1e5).toFixed(n >= 1e6 ? 1 : 2).replace(/\.0+$/, '') + 'L';
const P = id => CAT.products.find(p => p.id === id);
const img = (p, cls = '') => `<img class="${cls}" src="${p.img}" alt="${esc(p.name)}" loading="lazy">`;

// ---------- icons (simple line glyphs) ----------
const I = {
  day: '<svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" stroke-width="2"><circle cx="12" cy="12" r="4"/><path d="M12 2v2M12 20v2M4.9 4.9l1.4 1.4M17.7 17.7l1.4 1.4M2 12h2M20 12h2M4.9 19.1l1.4-1.4M17.7 6.3l1.4-1.4"/></svg>',
  brief: '<svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" stroke-width="2"><path d="M4 19V5M4 19h16M8 15l4-4 3 3 5-6"/></svg>',
  pipe: '<svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" stroke-width="2"><rect x="3" y="4" width="5" height="16" rx="1"/><rect x="10" y="4" width="5" height="11" rx="1"/><rect x="17" y="4" width="4" height="7" rx="1"/></svg>',
  quote: '<svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" stroke-width="2"><path d="M6 3h9l4 4v14H6z"/><path d="M9 12h7M9 16h7M9 8h3"/></svg>',
  kit: '<svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" stroke-width="2"><path d="M4 5h7v15H4zM13 5h7v15h-7z"/></svg>',
  order: '<svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" stroke-width="2"><path d="M3 7l9-4 9 4-9 4z"/><path d="M3 7v10l9 4 9-4V7"/></svg>',
  cost: '<svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" stroke-width="2"><rect x="5" y="3" width="14" height="18" rx="2"/><path d="M8 7h8M8 11h2M12 11h2M16 11h0M8 15h2M12 15h2"/></svg>',
  kiosk: '<svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" stroke-width="2"><rect x="4" y="3" width="16" height="13" rx="2"/><path d="M9 21h6M12 16v5"/></svg>',
  part: '<svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" stroke-width="2"><circle cx="8" cy="9" r="3"/><circle cx="17" cy="9" r="3"/><path d="M2 20c1-3 3-5 6-5s5 2 6 5M14 15c1-.6 2-1 3-1 3 0 5 2 5 6"/></svg>',
  ds: '<svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" stroke-width="2"><circle cx="7" cy="7" r="3"/><circle cx="17" cy="7" r="3"/><circle cx="7" cy="17" r="3"/><rect x="14" y="14" width="6" height="6" rx="1"/></svg>'
};
const SCREENS = [
  ['My day', [['myday', 'Sales: My day', I.day], ['brief', 'GM: Morning brief', I.brief]]],
  ['Sales', [['pipeline', 'Pipeline', I.pipe], ['quote', 'Configure & quote', I.quote], ['kit', 'Sales kit', I.kit]]],
  ['Operations', [['order', 'Order tracker', I.order], ['costing', 'Costing queue', I.cost], ['kiosk', 'Factory kiosk', I.kiosk]]],
  ['Network', [['partner', 'Franchise portal', I.part]]],
  ['Reference', [['system', 'Design system', I.ds]]]
];
const ALL = SCREENS.flatMap(g => g[1]);
const logo = `<svg viewBox="0 0 512 512" aria-hidden="true"><rect width="512" height="512" rx="120" fill="var(--side-act)"/><path d="M140 372V140H198L256 220L314 140H372V372H324V202L256 295L188 202V372H140Z" fill="var(--side)"/></svg>`;
function nav(cur) {
  $('#side').innerHTML = `<div class="brand">${logo}<div><b>Minimal Stroke OS</b><span>Minimal Stroke · Urban Jula · Liso Urbano</span></div></div>` +
    SCREENS.map(([g, items]) => `<div class="lbl">${g}</div>` + items.map(([id, t, ic]) =>
      `<a href="#${id}" ${id === cur ? 'aria-current="page"' : ''}><i>${ic}</i>${t}</a>`).join('')).join('') +
    `<div class="who"><b>${esc(WHO[cur] || WHO.myday)}</b><span>Signed in · sample user</span></div>`;
  $('#bottom').innerHTML = ALL.map(([id, t]) => `<a href="#${id}" ${id === cur ? 'aria-current="page"' : ''}>${t.replace(/^.*?: /, '')}</a>`).join('');
}
const WHO = { myday: 'Riya Deshpande · Sales Manager', brief: 'GM · Super Admin', pipeline: 'Riya Deshpande · Sales Manager', quote: 'Riya Deshpande · Sales Manager', kit: 'Riya Deshpande · Sales Manager', order: 'Operations Manager', costing: 'Cost Accountant', kiosk: 'Weaving kiosk · Plant A', partner: 'Urban Jula Nashik · Franchise owner', system: 'Design reference' };
const top = (t, sub, right = '') => `<div class="top"><div><h1>${t}</h1><p class="sub">${sub}</p></div>${right}</div>`;

// ---------- sample data (made up) ----------
const LEADS = [
  { n: 'Mehta residence, Baner', v: 412000, s: 'Instagram DM', o: 'RD', st: 0, h: 'hot', b: 'Minimal Stroke', age: '35 min' },
  { n: 'Joshi farmhouse, Lonavala', v: 286000, s: 'Website', o: 'RD', st: 0, h: 'warm', b: 'Urban Jula', age: '2 h' },
  { n: 'Café Terrace Nine', v: 640000, s: 'Architect', o: 'AK', st: 0, h: 'warm', b: 'Minimal Stroke', age: '1 d' },
  { n: 'Kulkarni villa, Kothrud', v: 535000, s: 'Walk-in', o: 'RD', st: 1, h: 'hot', b: 'Minimal Stroke', age: '3 d' },
  { n: 'Desai residence, Nashik', v: 198000, s: 'Franchise', o: 'SP', st: 1, h: 'warm', b: 'Urban Jula', age: '5 d' },
  { n: 'Skyline Developers (B2B)', v: 2840000, s: 'BDM', o: 'PS', st: 2, h: 'hot', b: 'Minimal Stroke', age: '6 d' },
  { n: 'Rao penthouse, Koregaon Park', v: 760000, s: 'Architect', o: 'RD', st: 2, h: 'warm', b: 'Minimal Stroke', age: '9 d' },
  { n: 'Patil bungalow, Aundh', v: 134000, s: 'Meta lead form', o: 'AK', st: 2, h: 'cold', b: 'Urban Jula', age: '14 d' },
  { n: 'Hotel Sahyadri Heights', v: 4120000, s: 'Exhibition', o: 'PS', st: 3, h: 'hot', b: 'Minimal Stroke', age: '11 d' },
  { n: 'Green Acres Resort', v: 1260000, s: 'BDM', o: 'PS', st: 3, h: 'warm', b: 'Liso Urbano', age: '18 d' },
  { n: 'Shah residence, Wakad', v: 248000, s: 'Walk-in', o: 'RD', st: 4, h: 'hot', b: 'Minimal Stroke', age: 'Booked' },
  { n: 'Naik weekend home, Alibaug', v: 372000, s: 'Instagram DM', o: 'AK', st: 4, h: 'hot', b: 'Urban Jula', age: 'Booked' }
];
const STAGES = ['Enquiry', 'Site visit', 'Quote sent', 'Negotiation', 'Booked'];

// ---------- screens ----------
const S = {};

S.myday = () => top('Good morning, Riya', 'Sunday 20 December · 6 follow-ups, 2 new leads, 1 delay to send',
  `<label class="search"><span class="mute">⌕</span><input id="q1" placeholder="Search leads, quotes, orders"></label>`) + `
<div class="grid g4" style="margin-bottom:16px">
  <div class="card kpi" style="display:flex;gap:16px;align-items:center"><div class="ring" style="--p:74"><b>74%</b></div><div><span>December target</span><b class="num">₹18.4L</b><span>of ₹25L · rank 3 of 12</span></div></div>
  <div class="card kpi"><span>Commission so far</span><b class="num">₹27,600</b><span class="d up">Slab 2 unlocks at 80%</span></div>
  <div class="card kpi"><span>Open pipeline</span><b class="num">₹62.5L</b><span>14 deals · 5 hot</span></div>
  <div class="card kpi"><span>Balances due from your customers</span><b class="num">₹3.9L</b><span>3 orders · links sent</span></div>
</div>
<div class="grid g2">
  <section class="card"><header><h2>New leads to answer</h2><span class="chip bad">SLA running</span></header>
    <ul class="rows">${LEADS.slice(0, 2).map((l, i) => `<li><span class="dot ${l.h}"></span><div class="t"><b>${esc(l.n)}</b><span>${l.s} · ${l.b} · ${inr(l.v)} est.</span></div><span class="chip ${i ? 'warn' : 'bad'}">${i ? '5 h left' : '25 min left'}</span><button class="btn sm p">Call</button></li>`).join('')}</ul></section>
  <section class="card"><header><h2>Follow-ups today</h2><span class="cnt">6 · 2 done</span></header>
    <ul class="rows">${[LEADS[3], LEADS[6], LEADS[9], LEADS[7]].map(l => `<li><span class="dot ${l.h}"></span><div class="t"><b>${esc(l.n)}</b><span>${STAGES[l.st]} · ${inr(l.v)} · viewed swing catalogue 3× yesterday</span></div><button class="btn sm">WhatsApp</button><button class="btn sm p">Call</button></li>`).join('')}</ul></section>
  <section class="card"><header><h2>Delay to tell a customer</h2><span class="chip warn">Draft ready</span></header>
    <p class="mute sm">MS/SO/26-27/0412 · Kulkarni villa</p>
    <p style="margin:8px 0" class="cause">New delivery date <b>9 Jan</b> instead of 2 Jan. Reason drafted from the factory: the Honey wicker lot for the 3 single seaters arrives on 23 Dec (PO-2291), so weaving starts 2 days late.</p>
    <div style="display:flex;gap:8px;flex-wrap:wrap"><button class="btn p">Send on company WhatsApp</button><button class="btn">I called them</button><button class="btn ghost">Edit text</button></div></section>
  <section class="card"><header><h2>Quotes about to expire</h2><span class="cnt">3 this week</span></header>
    <ul class="rows">${[['MS/QT/26-27/0398', 'Rao penthouse', 'Tue', 760000], ['UJ/QT/26-27/0145', 'Patil bungalow', 'Wed', 134000], ['MS/QT/26-27/0391', 'Café Terrace Nine', 'Fri', 640000]].map(q => `<li><div class="t"><b>${q[0]}</b><span>${q[1]} · expires ${q[2]}</span></div><span class="num">${inr(q[3])}</span><button class="btn sm">Extend once</button></li>`).join('')}</ul></section>
</div>`;

S.brief = () => top('Bookings are 14% ahead of November; two orders need you today', 'GM morning brief · Sunday 20 December · sent 7:00 am to app and email') + `
<div class="grid g4" style="margin-bottom:16px">
 ${[['Bookings this month', '₹1.12 Cr', '+14% vs Nov', 'up'], ['Open order book', '₹2.86 Cr', '41 orders', ''], ['On time in full', '87%', 'target 92%', 'down'], ['Collected yesterday', '₹9.4L', 'UPI 5.1 · bank 3.6 · cash 0.7', '']].map(k => `<div class="card kpi"><span>${k[0]}</span><b class="num">${k[1]}</b><span class="d ${k[3]}">${k[2]}</span></div>`).join('')}
</div>
<p class="insight" style="margin-bottom:16px"><b>In plain words:</b> Urban Jula swings drove the jump (+₹18L, mostly Instagram leads). Weaving is the bottleneck at 118% load for the next 9 days, which is why 4 orders are at risk. Cash is fine; ₹11.2L of balances fall due this week.</p>
<div class="grid g2">
 <section class="card"><header><h2>Waiting for your approval</h2><span class="cnt">4</span></header>
  <ul class="rows" id="appr">${[['Discount 46% · Hotel Sahyadri Heights', 'BDM Pankaj S. · above Sales Head limit (40%) · margin stays above floor'], ['Storage charge waiver 70% · Joshi farmhouse', 'Sales Head can waive up to 50%'], ['MRP change · Reva Sofa – Two Seater', 'Aluminium rate +6% · ₹67,000 → ₹71,300 from 27 Dec'], ['Credit 30 days · Urban Jula Nashik', 'Franchise request · limit ₹6L']].map((a, i) => `<li data-i="${i}"><div class="t"><b>${a[0]}</b><span>${a[1]}</span></div><button class="btn sm" data-a="no">Decline</button><button class="btn sm p" data-a="ok">Approve</button></li>`).join('')}</ul></section>
 <section class="card"><header><h2>Needs attention</h2><span class="cnt">with the reason</span></header>
  <div class="grid" style="gap:8px">
   <p class="cause bad"><b>SO 0388 late 3 days</b> · weaving: Balaji rope 1104 short 270 m; next lot on PO-2287 due 23 Dec.</p>
   <p class="cause"><b>SO 0412 at risk</b> · Honey wicker lot arrives 23 Dec; salesperson has a delay draft ready.</p>
   <p class="cause"><b>Weaving at 118% load</b> · suggestion: move 6 seats to job-work weaver (Shree Weaves, 4 days).</p>
   <p class="cause"><b>Quote ₹41.2L to Hotel Sahyadri</b> expires Friday · last contact 6 days ago.</p>
  </div></section>
 <section class="card"><header><h2>Bookings by brand · December</h2></header>
  <div class="bars">${[['Minimal Stroke', 7140000], ['Urban Jula', 3060000], ['Liso Urbano', 1000000]].map(b => `<div><span>${b[0]}</span><div class="bar"><i style="width:${b[1] / 71400}%"></i></div><span class="num">${lakh(b[1])}</span></div>`).join('')}</div></section>
 <section class="card"><header><h2>Pipeline flags</h2></header>
  <ul class="rows">${[['ok', '3 deals moved to negotiation', '₹62L combined'], ['bad', '5 leads not contacted within SLA', '2 from Meta ads'], ['warn', 'Average discount 24% (Nov 21%)', 'Hospitality segment'], ['ok', 'Win rate 36% this month', 'up from 33.6%']].map(f => `<li><span class="chip ${f[0]}">${f[0] === 'ok' ? 'Green' : f[0] === 'bad' ? 'Red' : 'Watch'}</span><div class="t"><b>${f[1]}</b><span>${f[2]}</span></div></li>`).join('')}</ul></section>
</div>`;

S.pipeline = () => top('Pipeline', '14 open deals · ₹1.31 Cr · drag a card to move it (demo shows the layout)',
  `<div class="tabs" id="pf">${['All brands', 'Minimal Stroke', 'Urban Jula', 'Liso Urbano'].map((b, i) => `<button aria-pressed="${!i}">${b}</button>`).join('')}</div>`) + `
<div class="board" id="board"></div>
<div class="grid g3" style="margin-top:16px">
 <div class="card kpi"><span>Quote to order · showroom / projects</span><b>38% / 22%</b></div>
 <div class="card kpi"><span>Average order value · retail / projects</span><b>₹2.4L / ₹14.8L</b></div>
 <div class="card kpi"><span>Top lost reason this month</span><b>Price / budget</b><span>then lead time</span></div>
</div>`;
function board(f) {
  const ls = LEADS.filter(l => !f || l.b === f);
  $('#board').innerHTML = STAGES.map((s, i) => {
    const c = ls.filter(l => l.st === i);
    return `<div class="col"><header>${s}<span>${c.length} · ${lakh(c.reduce((a, l) => a + l.v, 0))}</span></header>` + c.map(l =>
      `<div class="deal"><div style="display:flex;justify-content:space-between;gap:8px"><b>${esc(l.n)}</b><span class="dot ${l.h}" title="${l.h}"></span></div><span class="v num">${inr(l.v)}</span><div class="m"><span class="chip">${l.b}</span><span>${l.s}</span><span>· ${l.age}</span><span class="av" style="width:24px;height:24px;font-size:10px;margin-left:auto">${l.o}</span></div></div>`).join('') + '</div>';
  }).join('');
}

// ----- configurator -----
const Q = { pid: 103, sets: [{ q: 3, w: 10, f: 35, c: 3 }, { q: 2, w: 20, f: 46, c: 12 }], cur: 0, disc: 18, tab: 'primary', series: 'Premium' };
const W = id => CAT.weave.find(x => x.id === id), F = id => CAT.fabric.find(x => x.id === id), C = id => CAT.coat.find(x => x.id === id);
const sofas = [103, 91, 218, 116, 110, 158, 990, 190, 255, 123, 128, 129, 141, 179, 152];
S.quote = () => top('Configure & quote', 'Kulkarni villa, Kothrud · deal ₹5.35L · MS/QT/26-27/0415 (draft)',
  `<div class="tabs" id="qt">${[['selection', 'Selection'], ['primary', 'Primary'], ['sheet', 'Material sheet']].map(t => `<button data-t="${t[0]}" aria-pressed="${Q.tab === t[0]}">${t[1]}</button>`).join('')}</div>`) + `
<div class="cfg"><section class="card" id="cfgL"></section><section class="card" id="cfgR"></section></div>`;
function cfg() {
  const p = P(Q.pid), s = Q.sets[Q.cur];
  const slot = (title, list, key, pick) => `<div class="slot"><div><span>${title}</span><span class="mute">${esc(pick(s[key]).name)}</span></div><div class="sw">${list.map(o => `<button data-k="${key}" data-v="${o.id}" aria-pressed="${s[key] === o.id}" title="${esc(o.name)}"><img src="${o.img}" alt="${esc(o.name)}"></button>`).join('')}</div></div>`;
  $('#cfgL').innerHTML = `<div class="picker">${sofas.map(id => { const x = P(id); return `<button data-p="${id}" aria-pressed="${id === Q.pid}">${img(x)}${esc(x.name.split(' - ')[0])}</button>`; }).join('')}</div>
  <div class="hero" style="margin-top:12px"><div class="ph">${img(p)}</div><div style="display:grid;gap:8px">
   <span class="chip acc" style="width:max-content">${p.brand}</span><h2 style="font-size:22px">${esc(p.name)}</h2>
   <p class="mute sm">MRP ${inr(p.mrp)} incl. GST · aluminium frame · lead time 6–7 weeks</p>
   <div class="tabs" id="ser">${['Premium', 'Project Series'].map(x => `<button aria-pressed="${Q.series === x}">${x}</button>`).join('')}</div>
   <p class="sm mute">${Q.series === 'Premium' ? 'Agora fabric · Rehau wicker · Jindal aluminium · 5-year warranty' : 'Minimal Stroke fabric and wicker · Jindal aluminium · 2-year warranty'}</p></div></div>
  <h3 style="margin-top:16px">Material sets on this line</h3><p class="sm mute" style="margin-bottom:8px">Different units can have different finishes. Pick a set, then its swatches.</p>
  <div class="sets">${Q.sets.map((x, i) => `<div class="set" aria-current="${i === Q.cur}"><button class="btn ghost sm" data-set="${i}">Set ${i + 1}</button><div class="mini"><img src="${W(x.w).img}" alt=""><img src="${F(x.f).img}" alt=""><img src="${C(x.c).img}" alt=""><span class="sm mute" style="margin-left:8px;align-self:center">${esc(W(x.w).name)} · ${esc(F(x.f).name)}</span></div><div class="qty"><button data-dq="${i}|-1" aria-label="Fewer">−</button><b class="num">${x.q}</b><button data-dq="${i}|1" aria-label="More">+</button></div></div>`).join('')}
   <button class="btn sm" id="addset" style="width:max-content">+ Add material set</button></div>
  ${slot('Wicker / rope', CAT.weave, 'w', W)}${slot('Base and back cushion fabric', CAT.fabric, 'f', F)}${slot('Powder coat', CAT.coat, 'c', C)}
  <p class="sm" style="margin-top:12px"><span class="chip ok">In stock</span> ${esc(W(s.w).name)}: 420 m on hand · enough for this set</p>`;
  quoteR();
}
function quoteR() {
  const p = P(Q.pid), qty = Q.sets.reduce((a, x) => a + x.q, 0), t = P(93);
  const lines = [[p, qty, p.mrp], [t, 1, t.mrp]];
  const gross = lines.reduce((a, l) => a + l[1] * l[2], 0), d = gross * Q.disc / 100, del = 6500, net = gross - d + del;
  const lim = Q.disc <= 22 ? ['ok', 'Within your limit (22%)'] : Q.disc <= 30 ? ['warn', 'Needs BDM approval'] : Q.disc <= 40 ? ['warn', 'Needs Sales Head approval'] : Q.disc <= 50 ? ['bad', 'Needs GM approval'] : ['bad', 'Needs MD approval'];
  const floor = Q.disc > 44 ? '<span class="chip bad">Pricing check: needs GM</span>' : '<span class="chip ok">Pricing check OK</span>';
  let body;
  if (Q.tab === 'selection') body = `<p class="sm mute" style="margin-bottom:8px">Options for the customer to choose from. No total is shown.</p>` +
    [103, 218, 110].map(id => { const x = P(id); return `<div class="qline">${img(x)}<div><b>${esc(x.name)}</b><div class="sm mute">Option · ${esc(W(Q.sets[0].w).name)} · ${esc(F(Q.sets[0].f).name)}</div></div><span class="num">${inr(x.mrp)}</span></div>`; }).join('') +
    `<button class="btn p" style="margin-top:12px;width:100%">Make Primary quote from chosen options</button>`;
  else if (Q.tab === 'sheet') body = Q.sets.map((x, i) => `<div style="border:1px solid var(--line);border-radius:var(--r);padding:12px;margin-bottom:10px"><div style="display:flex;justify-content:space-between"><b>${esc(p.name)} · Set ${i + 1}</b><span class="mute sm">${x.q} units</span></div>
    <div class="grid g3" style="margin-top:10px;gap:10px">${[['Wicker / rope', W(x.w)], ['Cushion fabric', F(x.f)], ['Powder coat', C(x.c)]].map(([k, o]) => `<div style="display:flex;gap:8px;align-items:center"><img src="${o.img}" alt="" style="width:44px;height:44px;border-radius:50%"><div class="sm"><span class="mute">${k}</span><br><b>${esc(o.name)}</b></div></div>`).join('')}</div></div>`).join('') +
    `<button class="btn p" style="width:100%">Send for customer OTP approval</button>`;
  else body = lines.map(l => `<div class="qline">${img(l[0])}<div><b>${esc(l[0].name)}</b><div class="sm mute">${l[1]} × ${inr(l[2])}${l[0] === p ? ` · ${Q.sets.length} material sets` : ''}</div></div><span class="num">${inr(l[1] * l[2])}</span></div>`).join('') +
    `<div class="qline"><span></span><div><b>Delivery & installation</b><div class="sm mute">Pune city band · loading, transport, installation</div></div><span class="num">${inr(del)}</span></div>
    <label class="l" style="margin-top:12px">Discount ${Q.disc}%<input type="range" id="disc" min="0" max="60" value="${Q.disc}"></label>
    <div style="display:flex;gap:6px;flex-wrap:wrap"><span class="chip ${lim[0]}">${lim[1]}</span>${floor}</div>
    <div class="tot num"><span class="mute">MRP total</span><span>${inr(gross)}</span><span class="mute">Discount</span><span>−${inr(d)}</span><span class="mute">Delivery</span><span>${inr(del)}</span><span class="g">Total incl. GST</span><span class="g">${inr(net)}</span><span class="mute sm">of which GST 18%</span><span class="sm mute">${inr(net * 18 / 118)}</span><span class="mute">Advance 50% to start</span><span><b>${inr(net / 2)}</b></span><span class="mute">Promised delivery</span><span>6 Feb (calculated)</span></div>
    <div class="grid" style="grid-template-columns:1fr 1fr;gap:8px;margin-top:14px"><button class="btn">Share on WhatsApp</button><button class="btn a">Payment link</button></div>`;
  $('#cfgR').innerHTML = `<header style="display:flex;justify-content:space-between;margin-bottom:6px"><h2>${Q.tab === 'selection' ? 'Selection quote' : Q.tab === 'sheet' ? 'Material-selection sheet' : 'Primary quote'}</h2><span class="chip">Draft</span></header>` + body;
}

// ----- costing -----
const REQ = [
  { id: 'CR-0231', t: 'Kiyoshi single, 10% wider, rope back', who: 'Riya D.', due: '6 h left', st: 'warn', pid: 103 },
  { id: 'CR-0230', t: 'Swing like customer photo, teak seat', who: 'Ankit K.', due: 'Overdue 2 h', st: 'bad', pid: 141 },
  { id: 'CR-0229', t: 'Lagori chair × 40, project series', who: 'Pankaj S.', due: '19 h left', st: 'ok', pid: 190 },
  { id: 'CR-0228', t: 'Naomi table 2.4 m, stone top', who: 'Riya D.', due: 'Waiting for info', st: '', pid: 195 }
];
const CS = [['Aluminium', 'kg', 7.4, 375, 1], ['Wicker (Rehau)', 'kg', 3.6, 560, 1], ['Agora fabric', 'm', 4.5, 1350, 0], ['Cushion & foam', 'lot', 1, 3600, 0], ['Powder coating', 'lot', 1, 1900, 0], ['Fabrication labour', 'lot', 1, 2600, 0], ['Weaving labour', 'lot', 1, 3400, 0], ['Hardware & accessories', 'lot', 1, 900, 0]];
S.costing = () => top('Costing queue', '9 open · average turnaround 17 h · 92% within 24 h this month') + `
<div class="grid" style="grid-template-columns:minmax(0,1fr) minmax(0,1.6fr);gap:16px;align-items:start" id="cgrid">
 <section class="card"><div class="tabs" style="margin-bottom:10px">${['New 3', 'In progress 4', 'Waiting 1', 'Overdue 1'].map((t, i) => `<button aria-pressed="${i === 1}">${t}</button>`).join('')}</div>
 <ul class="rows">${REQ.map((r, i) => `<li><img src="${P(r.pid).img}" alt="" style="width:48px;height:48px;object-fit:contain;background:#fff;border-radius:6px"><div class="t"><b>${r.id} · ${esc(r.t)}</b><span>${r.who}</span></div><span class="chip ${r.st}">${r.due}</span></li>`).join('')}</ul></section>
 <section class="card"><header><div><h2>CR-0231 · Kiyoshi single, 10% wider</h2><p class="sm mute">From Riya D. · Kulkarni villa · needed by Tue · photo and sketch attached</p></div><span class="chip warn">6 h left</span></header>
 <div class="scroll"><table><thead><tr><th>Item</th><th class="r">Qty</th><th class="r">+10% waste</th><th class="r">Rate</th><th class="r">Cost</th></tr></thead><tbody id="cs"></tbody></table></div>
 <div class="grid g4" style="margin-top:12px" id="cout"></div>
 <div style="display:flex;gap:8px;flex-wrap:wrap;margin-top:12px"><button class="btn">Ask Sales for info</button><button class="btn">Tag Production Engineer</button><button class="btn p">Submit price</button></div>
 <p class="sm mute" style="margin-top:8px">Sales will see only the price. Cost and margin stay with costing roles.</p></section>
</div>`;
function costCalc() {
  let tot = 0;
  $('#cs').innerHTML = CS.map((r, i) => { const q = r[4] ? r[2] * 1.1 : r[2], c = q * r[3]; tot += c;
    return `<tr><td>${r[0]}</td><td class="r"><input class="f num" style="width:84px;text-align:right" data-cs="${i}" value="${r[2]}" inputmode="decimal" aria-label="${r[0]} quantity"> ${r[1]}</td><td class="r num">${r[4] ? q.toFixed(2) : '–'}</td><td class="r num">${inr(r[3])}</td><td class="r num">${inr(c)}</td></tr>`; }).join('') +
    `<tr><td colspan="4"><b>Total</b> · factory 8% · transport 1.5%</td><td class="r num"><b>${inr(tot)}</b></td></tr>`;
  const grand = tot * 1.08, mrp = Math.ceil((grand * 3.8 + tot * 0.015) / 100) * 100, m = pr => Math.round((pr / 1.18 - grand) / (pr / 1.18) * 100);
  $('#cout').innerHTML = [['Suggested MRP', inr(mrp), '×3.8 · rounded up to ₹100'], ['Retail margin', m(mrp) + '%', 'at MRP'], ['Dealer 50%', m(mrp * .5) + '%', inr(mrp * .5)], ['Franchise 60%', m(mrp * .4) + '%', inr(mrp * .4)]].map(k => `<div class="kpi" style="padding:10px;border:1px solid var(--line);border-radius:var(--r)"><span>${k[0]}</span><b class="num" style="font-size:22px">${k[1]}</b><span>${k[2]}</span></div>`).join('');
}

// ----- order tracker -----
const ROUTE = [['Cutting', 'done'], ['Fabrication', 'done'], ['Coating', 'done', 'job work'], ['Weaving', 'now'], ['Cushions', '', 'job work'], ['Assembly', ''], ['QC', ''], ['Packing', '']];
S.order = () => top('MS/SO/26-27/0412 · Kulkarni villa', 'Minimal Stroke · Showroom Baner · owner Riya D. · promised 2 Jan → 9 Jan', `<span class="chip warn">At risk</span>`) + `
<div class="grid g4" style="margin-bottom:16px">${[['Order value', '₹5,35,000'], ['Received', '₹2,67,500'], ['Balance', '₹2,67,500'], ['Made', '46%']].map(k => `<div class="card kpi"><span>${k[0]}</span><b class="num">${k[1]}</b></div>`).join('')}</div>
<section class="card" style="margin-bottom:16px"><header><h2>Kickoff gate</h2><span class="chip ok">Released 2 Dec</span></header>
 <div class="gate">${['Advance 50% received', 'Signed quote verified', 'Material sheet approved by OTP', 'Site details captured'].map(g => `<div><span class="chip ok">✓</span>${g}</div>`).join('')}</div></section>
<p class="cause" style="margin-bottom:16px"><b>Why it is at risk:</b> weaving slowed. Honey wicker lot has 380 m; the three single seaters need 650 m. Next lot on PO-2291, due 23 Dec. Delay draft sent to Riya for the customer.</p>
<div class="grid" style="gap:12px;margin-bottom:16px">${[[103, 'Kiyoshi Sofa – Single Seater × 3', 'Set 1 · Honey wicker · Agora Terracota', 3, 'Weaving · Bench 2 · Santosh M. · 1 of 3 done'], [91, 'Zen Sofa – Single Seater × 2', 'Set 2 · Rope dark beige · Agora Marino', 4, 'Cushions · at Comfort Cushions (job work) · due back 24 Dec'], [93, 'Zen Center Table × 1', 'Glass top (job work)', 2, 'Coating · at Shree Coatings · due back 22 Dec']].map(l => `
 <section class="card"><div style="display:grid;grid-template-columns:64px minmax(0,1fr);gap:12px;align-items:center">${img(P(l[0]), '')}<div><b>${l[1]}</b><p class="sm mute">${l[2]}</p></div></div>
 <div class="route">${ROUTE.map((r, i) => `<div class="${i < l[3] ? 'done' : i === l[3] ? 'now' : ''} ${r[2] ? 'jw' : ''}">${r[0]}${r[2] ? '<b>job work</b>' : ''}</div>`).join('')}</div>
 <p class="sm" style="margin-top:6px"><b>Now:</b> ${l[4]}</p></section>`).join('')}</div>
<div class="grid g2">
 <section class="card"><header><h2>Payment schedule</h2></header><ul class="rows">
  <li><div class="t"><b>Advance 50%</b><span>Razorpay UPI · 1 Dec · receipt voucher RV/26-27/0311</span></div><span class="chip ok">Received</span></li>
  <li><div class="t"><b>Balance 50%</b><span>Requested at final QC · dispatch waits for it</span></div><button class="btn sm a">Create payment link</button></li></ul></section>
 <section class="card"><header><h2>Timeline</h2></header><ul class="rows sm">${[['20 Dec', 'Delay draft prepared for customer'], ['18 Dec', 'Frames coated, returned from Shree Coatings · QC passed'], ['9 Dec', 'Fabrication done · 5 frames'], ['2 Dec', 'Released to factory by Operations Manager'], ['1 Dec', 'Advance received · order confirmed']].map(t => `<li><span class="mute" style="width:56px">${t[0]}</span><span class="t">${t[1]}</span></li>`).join('')}</ul></section>
</div>`;

// ----- kiosk -----
const KL = { en: ['Start', 'Pause', 'Done', 'Pieces done', 'Need material', 'Report a problem', 'Scan job card'], hi: ['शुरू करें', 'रोकें', 'पूरा हुआ', 'पूरे नग', 'माल चाहिए', 'समस्या बताएं', 'जॉब कार्ड स्कैन करें'], mr: ['सुरू करा', 'थांबवा', 'पूर्ण झाले', 'पूर्ण नग', 'माल हवा', 'समस्या सांगा', 'जॉब कार्ड स्कॅन करा'] };
const K = { lang: 'hi', n: 1, run: true };
S.kiosk = () => top('Factory kiosk', 'Shared tablet at the weaving bench · workers scan their ID · logs out after 30 s idle') + `<div class="kiosk" id="kio"></div>`;
function kiosk() {
  const L = KL[K.lang], p = P(103);
  $('#kio').innerHTML = `<div class="kh"><div><div style="font-size:14px;opacity:.7">Weaving · Bench 2 · Plant A</div><div style="font-size:28px;font-weight:800">Santosh M.</div></div>
   <div class="klang" style="display:flex;gap:6px">${[['hi', 'हिंदी'], ['mr', 'मराठी'], ['en', 'English']].map(l => `<button data-l="${l[0]}" aria-pressed="${K.lang === l[0]}">${l[1]}</button>`).join('')}</div></div>
   <div class="job"><img src="${p.img}" alt=""><div><div style="font-size:14px;opacity:.7">JC-2291 · SO 0412 · Set 1</div><div style="font-size:26px;font-weight:800;line-height:1.15">Kiyoshi Single Seater</div><div style="margin-top:6px;display:flex;gap:10px;align-items:center"><img src="${W(10).img}" alt="" style="width:40px;height:40px;border-radius:50%"><span>${esc(W(10).name)} · lot L-1104-B</span></div></div></div>
   <div style="display:flex;justify-content:space-between;align-items:center;flex-wrap:wrap;gap:14px"><div><div style="font-size:15px;opacity:.7">${L[3]}</div><div class="cnt"><button data-n="-1" aria-label="minus">−</button><span>${K.n} / 3</span><button data-n="1" aria-label="plus">+</button></div></div>
   <div style="font-size:15px;opacity:.8">${K.run ? '● 1 h 42 min on this job' : 'Paused'}</div></div>
   <div class="big"><button data-k="run" style="background:${K.run ? '#33373a' : '#1f8a4c'};color:#fff">${K.run ? L[1] : L[0]}<small>${K.run ? 'Pause' : 'Start'}</small></button><button data-k="done" style="background:#e8452c;color:#fff">${L[2]}<small>Done</small></button></div>
   <div class="big"><button style="background:#2a2e31;color:#fff">${L[4]}<small>Need material</small></button><button style="background:#2a2e31;color:#fff">${L[5]}<small>Photo to supervisor</small></button><button style="background:#2a2e31;color:#fff">${L[6]}<small>Next job</small></button></div>`;
}

// ----- partner -----
S.partner = () => top('Namaste, Urban Jula Nashik', 'Franchise owner portal · Urban Jula and Minimal Stroke · prices shown are your net prices', `<button class="btn p">New customer quote</button>`) + `
<div class="grid g4" style="margin-bottom:16px">
 <div class="card kpi" style="display:flex;gap:16px;align-items:center"><div class="ring" style="--p:75"><b>75%</b></div><div><span>December target</span><b class="num">₹11.2L</b><span>of ₹15L</span></div></div>
 <div class="card kpi"><span>Outstanding</span><b class="num">₹1.8L</b><span>credit available ₹4.2L</span></div>
 <div class="card kpi"><span>Festive scheme</span><b class="num">+2%</b><span>₹3.8L more to unlock</span></div>
 <div class="card kpi"><span>Lead commission earned</span><b class="num">₹14,250</b><span>2 Minimal Stroke leads won</span></div>
</div>
<div class="grid g2">
 <section class="card"><header><h2>My orders</h2><span class="cnt">4 open</span></header><ul class="rows">${[[141, 'UJ/SO/26-27/0088 · Varuna swing', 'Weaving', 'warn', 'Promised 8 Jan'], [123, 'UJ/SO/26-27/0085 · Kiyoshi swing × 2', 'Ready to ship', 'ok', 'Pay ₹96,000 to dispatch'], [170, 'UJ/SO/26-27/0081 · A Stand × 2', 'Dispatched', 'ok', 'Arrives 22 Dec'], [129, 'UJ/SO/26-27/0079 · Amore swing (display)', 'Delivered', '', 'Sold 14 Dec']].map(o => `<li><img src="${P(o[0]).img}" alt="" style="width:44px;height:44px;object-fit:contain;background:#fff;border-radius:6px"><div class="t"><b>${o[1]}</b><span>${o[4]}</span></div><span class="chip ${o[3]}">${o[2]}</span></li>`).join('')}</ul></section>
 <section class="card"><header><h2>Leads sent to you by Minimal Stroke</h2><span class="chip warn">1 needs a call today</span></header><ul class="rows">${[['Desai residence, Nashik', 'Swing for balcony · Instagram', 'Call within 24 h', 'warn'], ['Kale bungalow, Gangapur Rd', 'Quote sent 15 Dec', 'Follow up Tue', ''], ['Hotel Panchavati Grand', 'Site visit done', 'Quote due', 'ok']].map(l => `<li><div class="t"><b>${l[0]}</b><span>${l[1]}</span></div><span class="chip ${l[3]}">${l[2]}</span></li>`).join('')}</ul></section>
 <section class="card"><header><h2>Account</h2></header><ul class="rows"><li><div class="t"><b>Invoice INV/26-27/0391</b><span>Due 24 Dec</span></div><span class="num">₹1,80,000</span><button class="btn sm a">Pay now</button></li><li><div class="t"><b>Security deposit</b><span>Held by Minimal Stroke</span></div><span class="num">₹3,00,000</span></li></ul></section>
 <section class="card"><header><h2>Quick actions</h2></header><div class="grid g2" style="gap:8px">${['Order from catalogue', 'Open Sales kit', 'Request display piece', 'Training or marketing kit'].map(a => `<button class="btn">${a}</button>`).join('')}</div></section>
</div>`;

// ----- sales kit -----
const KIT = { b: 'Minimal Stroke', present: false, q: '' };
S.kit = () => top('Sales kit', 'Catalogues, products and tracked share links · Present mode hides prices', `<div style="display:flex;gap:8px;flex-wrap:wrap"><label class="search"><span class="mute">⌕</span><input id="kq" placeholder="Search product or catalogue page"></label><button class="btn" id="pres" aria-pressed="false">Present</button></div>`) + `
<div class="tabs" id="kb" style="margin-bottom:14px">${['Minimal Stroke', 'Urban Jula', 'Liso Urbano'].map(b => `<button aria-pressed="${KIT.b === b}">${b}</button>`).join('')}</div>
<div class="grid g3" style="margin-bottom:16px">${[['Suave Lifestyles 2026', '118 pages', 'Minimal Stroke'], ['Suave Indoors', '96 pages', 'Minimal Stroke'], ['Urban Jula Catalogue 2026', '84 pages', 'Urban Jula'], ['Geomora Series', '42 pages', 'Minimal Stroke'], ['Furniture Beyond Walls', '64 pages', 'Liso Urbano']].filter(c => c[2] === KIT.b).map(c => `<div class="card" style="display:flex;justify-content:space-between;align-items:center;gap:8px"><div><b>${c[0]}</b><p class="sm mute">${c[1]} · edition Dec 2026</p></div><button class="btn sm p">Share tracked link</button></div>`).join('')}</div>
<div id="kitg"></div>`;
function kitGrid() {
  const ps = CAT.products.filter(p => p.brand === KIT.b && p.name.toLowerCase().includes(KIT.q));
  $('#kitg').className = KIT.present ? 'present' : '';
  $('#kitg').innerHTML = ps.length ? `<div class="kit">${ps.map(p => `<div class="prod"><div class="im">${img(p)}</div><div class="b"><b>${esc(p.name)}</b><span class="sm mute price">MRP ${inr(p.mrp)}</span><span class="sm mute">${p.type}</span></div></div>`).join('')}</div>` : `<p class="mute">Liso Urbano products will appear here after the catalogue import.</p>`;
}

// ----- design system -----
S.system = () => {
  const tk = ['--bg', '--surf', '--surf2', '--ink', '--mute', '--line', '--pri', '--acc', '--side', '--ok', '--warn', '--bad'];
  const cs = getComputedStyle(document.documentElement);
  return top('Design system', 'Tokens and components for the selected direction · switch A / B / C and Light / Dark above') + `
<section class="card" style="margin-bottom:16px"><h2 style="margin-bottom:10px">Colour</h2><div class="palette">${tk.map(t => `<div><i style="background:var(${t})"></i><span><b>${t.slice(2)}</b><br>${cs.getPropertyValue(t).trim()}</span></div>`).join('')}</div></section>
<div class="grid g2">
<section class="card"><h2 style="margin-bottom:10px">Type</h2><h1>Page title 32</h1><h2 style="margin:8px 0">Section title 17</h2><p>Body text 15 for screens people read all day; 16 inside inputs so phones don't zoom.</p><p class="sm mute" style="margin-top:6px">Small 13 for labels and meta.</p><p style="margin-top:10px;font-family:'Noto Sans Devanagari';font-size:20px;font-weight:700">काम शुरू करें · सुरू करा</p></section>
<section class="card"><h2 style="margin-bottom:10px">Controls</h2><div style="display:flex;gap:8px;flex-wrap:wrap"><button class="btn p">Primary</button><button class="btn a">Accent</button><button class="btn">Secondary</button><button class="btn ghost">Ghost</button></div>
 <div style="display:flex;gap:6px;flex-wrap:wrap;margin-top:12px"><span class="chip ok">Received</span><span class="chip warn">At risk</span><span class="chip bad">Overdue</span><span class="chip acc">Urban Jula</span><span class="chip">Draft</span></div>
 <label class="l" style="margin-top:12px">Customer mobile<input class="f" placeholder="98XXX XX123"></label><div class="tabs" style="margin-top:12px"><button aria-pressed="true">Selected</button><button aria-pressed="false">Option</button></div></section>
<section class="card"><h2 style="margin-bottom:10px">Status with a reason</h2><p class="cause">Weaving slowed: lot short 270 m; next lot 23 Dec.</p><p class="cause bad" style="margin-top:8px">Late 3 days · customer informed 18 Dec.</p></section>
<section class="card"><h2 style="margin-bottom:10px">Swatches & progress</h2><div class="sw">${CAT.fabric.slice(0, 8).map(f => `<button aria-pressed="false" title="${esc(f.name)}"><img src="${f.img}" alt="${esc(f.name)}"></button>`).join('')}</div><div class="bar" style="margin-top:14px"><i style="width:64%"></i></div></section>
</div>`;
};

// ---------- router & events ----------
function go() {
  const id = (location.hash || '#myday').slice(1), cur = S[id] ? id : 'myday';
  nav(cur); $('#main').innerHTML = S[cur]();
  if (cur === 'pipeline') board(''); if (cur === 'quote') cfg(); if (cur === 'costing') costCalc(); if (cur === 'kiosk') kiosk(); if (cur === 'kit') kitGrid();
  window.scrollTo(0, 0);
}
addEventListener('hashchange', go);
document.addEventListener('click', e => {
  const b = e.target.closest('button'); if (!b) return;
  const h = document.documentElement;
  if (b.dataset.dir) { h.dataset.dir = b.dataset.dir; $('#dirs').querySelectorAll('button').forEach(x => x.setAttribute('aria-pressed', x === b)); try { localStorage.msosDir = b.dataset.dir } catch (_) {} if (location.hash === '#system') go(); return; }
  if (b.dataset.theme) { h.dataset.theme = b.dataset.theme; $('#themes').querySelectorAll('button').forEach(x => x.setAttribute('aria-pressed', x === b)); try { localStorage.msosTheme = b.dataset.theme } catch (_) {} if (location.hash === '#system') go(); return; }
  if (b.closest('#pf')) { b.parentNode.querySelectorAll('button').forEach(x => x.setAttribute('aria-pressed', x === b)); board(b.textContent === 'All brands' ? '' : b.textContent); return; }
  if (b.closest('#appr')) { const li = b.closest('li'); li.innerHTML = `<div class="t"><b>${li.querySelector('b').textContent}</b><span>${b.dataset.a === 'ok' ? 'Approved by you just now · requester notified' : 'Declined · requester notified'}</span></div><span class="chip ${b.dataset.a === 'ok' ? 'ok' : 'bad'}">${b.dataset.a === 'ok' ? 'Approved' : 'Declined'}</span>`; return; }
  if (b.dataset.t) { Q.tab = b.dataset.t; b.parentNode.querySelectorAll('button').forEach(x => x.setAttribute('aria-pressed', x === b)); quoteR(); return; }
  if (b.dataset.p) { Q.pid = +b.dataset.p; cfg(); return; }
  if (b.closest('#ser')) { Q.series = b.textContent; cfg(); return; }
  if (b.dataset.k && b.closest('#cfgL')) { Q.sets[Q.cur][b.dataset.k] = +b.dataset.v; cfg(); return; }
  if (b.dataset.set) { Q.cur = +b.dataset.set; cfg(); return; }
  if (b.dataset.dq) { const [i, d] = b.dataset.dq.split('|').map(Number); Q.sets[i].q = Math.max(1, Q.sets[i].q + d); cfg(); return; }
  if (b.id === 'addset') { Q.sets.push({ q: 1, w: 28, f: 23, c: 11 }); Q.cur = Q.sets.length - 1; cfg(); return; }
  if (b.dataset.l) { K.lang = b.dataset.l; kiosk(); return; }
  if (b.dataset.n) { K.n = Math.min(3, Math.max(0, K.n + +b.dataset.n)); kiosk(); return; }
  if (b.dataset.k === 'run') { K.run = !K.run; kiosk(); return; }
  if (b.dataset.k === 'done') { K.n = 3; K.run = false; kiosk(); return; }
  if (b.closest('#kb')) { KIT.b = b.textContent; go(); return; }
  if (b.id === 'pres') { KIT.present = !KIT.present; b.setAttribute('aria-pressed', KIT.present); b.textContent = KIT.present ? 'Exit present (PIN)' : 'Present'; kitGrid(); return; }
});
document.addEventListener('input', e => {
  if (e.target.id === 'disc') { Q.disc = +e.target.value; quoteR(); const r = $('#disc'); r && r.focus(); }
  if (e.target.dataset.cs) { const v = parseFloat(e.target.value); if (!isNaN(v)) { CS[+e.target.dataset.cs][2] = v; const i = e.target.dataset.cs; costCalc(); const el = document.querySelector(`[data-cs="${i}"]`); el.focus(); el.setSelectionRange(el.value.length, el.value.length); } }
  if (e.target.id === 'kq') { KIT.q = e.target.value.toLowerCase(); kitGrid(); }
});
try {
  const d = localStorage.msosDir, t = localStorage.msosTheme;
  if (d) { document.documentElement.dataset.dir = d; document.querySelectorAll('#dirs button').forEach(x => x.setAttribute('aria-pressed', x.dataset.dir === d)); }
  if (t) { document.documentElement.dataset.theme = t; document.querySelectorAll('#themes button').forEach(x => x.setAttribute('aria-pressed', x.dataset.theme === t)); }
} catch (_) {}
document.querySelectorAll('#themes button').forEach(x => x.setAttribute('aria-pressed', x.dataset.theme === (document.documentElement.dataset.theme || 'light')));
go();
}
