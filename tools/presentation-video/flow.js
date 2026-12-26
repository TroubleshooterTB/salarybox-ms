// Rehearsal helper: run a few actions locally, then list the page and save a screenshot. node flow.js <file with actions>
const fs = require('fs'); const src = fs.readFileSync(process.argv[2], 'utf8');
const { chromium } = require('playwright'); const crypto = require('crypto');
const SECRET = 'local-test-secret-that-is-at-least-32-chars', uid = process.env.AS || '00000000-0000-0000-0000-0000000000f9';
const b64 = (o) => Buffer.from(JSON.stringify(o)).toString('base64url');
const hd = b64({ alg: 'HS256', typ: 'JWT' }), pl = b64({ sub: uid, role: 'authenticated', exp: Math.floor(Date.now() / 1000) + 14400 });
const token = `${hd}.${pl}.${crypto.createHmac('sha256', SECRET).update(`${hd}.${pl}`).digest('base64url')}`;
(async () => {
  const b = await chromium.launch(); const ctx = await b.newContext({ viewport: { width: 1600, height: 900 } });
  await ctx.addInitScript(([uid, token]) => { localStorage.setItem('sb-example-auth-token', JSON.stringify({ access_token: token, refresh_token: 'r', token_type: 'bearer', expires_in: 14400, expires_at: Math.floor(Date.now() / 1000) + 14400, user: { id: uid, aud: 'authenticated', role: 'authenticated' } }));
    const get = Storage.prototype.getItem; Storage.prototype.getItem = function (k) { return typeof k === 'string' && k.startsWith('ms-tour-') ? 'seen' : get.call(this, k); }; }, [uid, token]);
  await ctx.route('https://example.supabase.co/**', async (route) => { const req = route.request(); const url = new URL(req.url()); const cors = { 'access-control-allow-origin': '*', 'access-control-allow-headers': '*', 'access-control-expose-headers': 'content-range' };
    if (req.method() === 'OPTIONS') return route.fulfill({ status: 204, headers: cors });
    if (!url.pathname.startsWith('/rest/v1/')) return route.fulfill({ status: 200, headers: cors, contentType: 'application/json', body: '[]' });
    const r = await fetch('http://localhost:3002' + url.pathname.slice(8) + url.search, { method: req.method(), headers: { 'content-type': req.headers()['content-type'] || 'application/json', accept: req.headers()['accept'] || '*/*', prefer: req.headers()['prefer'] || '', range: req.headers()['range'] || '', authorization: 'Bearer ' + token }, body: ['GET', 'HEAD'].includes(req.method()) ? undefined : req.postData() });
    if (r.status >= 400) console.log('API', r.status, url.pathname, (await r.clone().text()).slice(0, 200));
    const out = { ...cors }; for (const k of ['content-type', 'content-range']) { const v = r.headers.get(k); if (v) out[k] = v; } return route.fulfill({ status: r.status, headers: out, body: Buffer.from(await r.arrayBuffer()) }); });
  const page = await ctx.newPage(); page.on('pageerror', (e) => console.log('PAGEERROR', e.message)); page.on('dialog', (d) => { console.log('DIALOG', d.message().slice(0, 200)); d.accept().catch(() => {}); });
  const B = 'http://localhost:3123';
  const dump = async (tag) => {
    const items = await page.evaluate(() => [...document.querySelectorAll('main button, main a, main input, main select, main textarea, main summary, main h1, main h2, main h3')].filter((e) => e.offsetParent).map((e) => {
      const t = (e.innerText || '').trim().replace(/\s+/g, ' ').slice(0, 60);
      return e.tagName.toLowerCase() + (e.placeholder ? ` ph="${e.placeholder}"` : '') + (t ? ` "${t}"` : '') + (e.getAttribute('href') ? ` → ${e.getAttribute('href')}` : '');
    }).filter((x, i, a) => a.indexOf(x) === i).slice(0, 150));
    console.log('==== ' + tag + ' ' + page.url()); console.log(items.join('\n'));
    await page.screenshot({ path: '/tmp/claude-0/s/714084230268/scratchpad/ex/' + tag + '.png', fullPage: !!process.env.FULL });
  };
  try { await eval('(async () => {' + src + '})()'); } catch (e) { console.log('ERR', e.message.split('\n')[0]); await dump('err'); }
  await b.close();
})();
