// Rehearsal helper: for each page, record its title, the line under it and its section headings (to write the narration).
const fs = require('fs'); const routes = fs.readFileSync(process.argv[2], 'utf8').trim().split('\n');
const { chromium } = require('playwright'); const crypto = require('crypto');
const SECRET = 'local-test-secret-that-is-at-least-32-chars', uid = '00000000-0000-0000-0000-0000000000f9';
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
    const out = { ...cors }; for (const k of ['content-type', 'content-range']) { const v = r.headers.get(k); if (v) out[k] = v; } return route.fulfill({ status: r.status, headers: out, body: Buffer.from(await r.arrayBuffer()) }); });
  const p = await ctx.newPage(); const res = [];
  for (const path of routes) {
    try {
      await p.goto('http://localhost:3123' + path); await p.waitForTimeout(2500);
      const info = await p.evaluate(() => { const m = document.querySelector('main') || document.body; const h1 = m.querySelector('h1');
        const sub = h1 ? (h1.parentElement.querySelector('p')?.innerText || '') : '';
        return { h1: h1?.innerText.replace(/\s+/g, ' ').trim() || '', sub: sub.trim(), h2: [...m.querySelectorAll('h2,h3')].map((x) => x.innerText.trim()).filter(Boolean).slice(0, 14),
          buttons: [...m.querySelectorAll('button')].map((x) => x.innerText.trim()).filter((t) => t && t.length < 40).slice(0, 18), rows: m.querySelectorAll('tr, li').length }; });
      res.push({ path, ...info });
    } catch (e) { res.push({ path, error: e.message.slice(0, 80) }); }
  }
  fs.writeFileSync(process.argv[3], JSON.stringify(res, null, 1)); await b.close();
})();
