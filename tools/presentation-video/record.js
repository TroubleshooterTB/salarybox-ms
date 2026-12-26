// Records one chapter of the team presentation: the browser works the app while the presenter's voice explains it.
//   node record.js <chapter name> [--local | --live]
// Each chapter (chapters/<name>.js) is a list of steps { say, do(h) }. Every line is spoken first (Kokoro voice), then
// the recording runs each step's actions while its line plays and waits for the line to finish. The voice track is
// laid at the times each step really started, so slow pages never pull the voice out of step with the screen.
//
// --local  the app on localhost:3123 talking to a local test database (rehearsal), signed in as a test person.
// --live   https://minimal-stroke-os.vercel.app, signed in once with the one-time code in $CODE_FILE (never printed).
//
// Output (in $OUT, default ./out): <chapter>.mp4 with the voice and soft subtitles, and <chapter>.log.
const { chromium } = require('playwright');
const crypto = require('crypto');
const fs = require('fs');
const path = require('path');
const { execFileSync } = require('child_process');

const name = process.argv[2];
const LIVE = process.argv.includes('--live');
const OUT = process.env.OUT || path.join(__dirname, 'out');
const VOICE_DIR = process.env.VOICE_DIR; // folder with the Kokoro model (kokoro-v1.0.onnx, voices-v1.0.bin) and venv
const PY = process.env.PY || path.join(VOICE_DIR || '', 'venv/bin/python');
const VOICE = process.env.VOICE || 'am_fenrir';
const SPEED = process.env.SPEED || '1.05';
const W = 1600, H = 900;
const BASE = LIVE ? 'https://minimal-stroke-os.vercel.app' : 'http://localhost:3123';
const GAP = 0.45; // seconds of quiet after each line

const chapter = require(path.join(__dirname, 'chapters', name + '.js'));
fs.mkdirSync(path.join(OUT, 'voice'), { recursive: true });
const logf = fs.createWriteStream(path.join(OUT, name + '.log'));
const log = (...a) => { const s = a.join(' '); console.log(s); logf.write(s + '\n'); };

// ---------- 1. speak every line ----------
const steps = chapter.steps.map((s, i) => ({ ...s, id: name + '-' + String(i).padStart(3, '0') + '-' + crypto.createHash('md5').update(VOICE + SPEED + (s.say || '')).digest('hex').slice(0, 8) }));
const lines = steps.filter((s) => s.say).map((s) => ({ id: s.id, text: s.say }));
const linesFile = path.join(OUT, name + '.lines.json');
fs.writeFileSync(linesFile, JSON.stringify(lines));
const dur = {};
if (lines.length) {
  const out = execFileSync(PY, ['-I', path.join(__dirname, 'tts_batch.py'), path.join(VOICE_DIR, 'model'), VOICE, SPEED, linesFile, path.join(OUT, 'voice')], { maxBuffer: 1e7 }).toString();
  for (const l of out.trim().split('\n')) { const [id, d] = l.split('\t'); dur[id] = +d; }
}

// ---------- 2. what every page gets: cursor, highlight box, phone masking ----------
const overlay = () => {
  const add = () => {
    if (document.getElementById('__cur')) return;
    const st = document.createElement('style');
    st.textContent = `#__cur{position:fixed;z-index:2147483647;pointer-events:none;width:22px;height:22px;margin:-3px 0 0 -3px;transition:transform .05s}
      #__cur svg{filter:drop-shadow(0 2px 3px rgba(0,0,0,.35))}
      .__ring{position:fixed;z-index:2147483646;pointer-events:none;width:36px;height:36px;margin:-18px 0 0 -18px;border-radius:50%;border:3px solid #e8452c;animation:__r .6s ease-out forwards}
      @keyframes __r{from{transform:scale(.3);opacity:1}to{transform:scale(1.6);opacity:0}}
      .__spot{position:fixed;z-index:2147483645;pointer-events:none;border:3px solid #e8452c;border-radius:10px;box-shadow:0 0 0 9999px rgba(15,16,18,.28);transition:all .35s ease}
      .__banner{position:fixed;z-index:2147483647;left:320px;bottom:40px;pointer-events:none;background:#121316;color:#fff;font:700 26px Manrope,system-ui,sans-serif;padding:16px 26px;border-radius:12px;border-left:8px solid #e8452c;box-shadow:0 10px 30px rgba(0,0,0,.25);animation:__b .4s ease-out}
      .__banner small{display:block;font-weight:500;font-size:17px;opacity:.75;margin-top:4px}
      @keyframes __b{from{transform:translateY(20px);opacity:0}to{transform:none;opacity:1}}`;
    document.documentElement.appendChild(st);
    const c = document.createElement('div'); c.id = '__cur';
    c.innerHTML = '<svg width="22" height="22" viewBox="0 0 24 24"><path d="M3 2l7 19 2.5-7.5L20 11z" fill="#121316" stroke="#fff" stroke-width="1.5"/></svg>';
    c.style.left = (window.__cx || 800) + 'px'; c.style.top = (window.__cy || 450) + 'px';
    document.documentElement.appendChild(c);
  };
  document.addEventListener('mousemove', (e) => { window.__cx = e.clientX; window.__cy = e.clientY; const c = document.getElementById('__cur'); if (c) { c.style.left = e.clientX + 'px'; c.style.top = e.clientY + 'px'; } }, true);
  document.addEventListener('mousedown', (e) => { const r = document.createElement('div'); r.className = '__ring'; r.style.left = e.clientX + 'px'; r.style.top = e.clientY + 'px'; document.documentElement.appendChild(r); setTimeout(() => r.remove(), 700); }, true);
  // Customer phone numbers never appear in the film: keep the first 2 and last 2 digits
  const PHONE = /(\+?91[\s-]?)?([6-9]\d)(\d{2}[\s-]?\d{3})(\d{1,1})(\d{2})\b/g;
  const mask = (n) => { if (!n || !n.nodeValue || n.parentElement?.closest('#__cur,.__banner,script,style')) return;
    const v = n.nodeValue; if (!/\d{5}/.test(v.replace(/[\s-]/g, ''))) return;
    const m = v.replace(PHONE, (all, cc, a, mid, x, b) => (cc || '') + a + mid.replace(/\d/g, 'X') + 'X' + b);
    if (m !== v) n.nodeValue = m; };
  const walk = (root) => { const t = document.createTreeWalker(root, NodeFilter.SHOW_TEXT); let n; while ((n = t.nextNode())) mask(n); };
  new MutationObserver((ms) => { for (const m of ms) { if (m.type === 'characterData') mask(m.target); m.addedNodes.forEach((a) => a.nodeType === 3 ? mask(a) : a.nodeType === 1 && walk(a)); } })
    .observe(document, { subtree: true, childList: true, characterData: true });
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', () => { add(); walk(document.body); }); else { add(); walk(document.body); }
  setInterval(add, 500);
};

(async () => {
  const browser = await chromium.launch(LIVE ? { args: ['--disable-blink-features=AutomationControlled'] } : {});
  const liveUA = LIVE ? { userAgent: `Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/${browser.version()} Safari/537.36`, locale: 'en-IN' } : {};
  const ctx = await browser.newContext({ viewport: { width: W, height: H }, deviceScaleFactor: 1, recordVideo: { dir: path.join(OUT, 'raw'), size: { width: W, height: H } }, serviceWorkers: 'block', ...liveUA });
  if (LIVE) await ctx.addInitScript(() => { Object.defineProperty(navigator, 'webdriver', { get: () => undefined }); });
  await ctx.addInitScript(overlay);
  await ctx.addInitScript(() => {
    try { localStorage.setItem('ms-os-theme', 'light'); } catch {}
    // the app's guided tours are for first-time users, not for the film
    const get = Storage.prototype.getItem;
    Storage.prototype.getItem = function (k) { return typeof k === 'string' && k.startsWith('ms-tour-') ? 'seen' : get.call(this, k); };
  });

  if (!LIVE) await localAuth(ctx, process.env.AS || '00000000-0000-0000-0000-0000000000f9');
  if (LIVE) {
    // sign in once (before the recording page opens, so it is not in the film), reusing the saved browser state if any
    const state = path.join(OUT, 'live-state.json');
    if (fs.existsSync(state)) {
      const s = JSON.parse(fs.readFileSync(state, 'utf8'));
      await ctx.addCookies(s.cookies || []);
      await ctx.addInitScript((ls) => { if (location.hostname.endsWith('vercel.app')) for (const [k, v] of ls) if (!localStorage.getItem(k)) localStorage.setItem(k, v); }, s.ls || []);
    }
  }

  const page = await ctx.newPage();
  const t0 = Date.now();
  const now = () => (Date.now() - t0) / 1000;
  page.on('pageerror', (e) => log('PAGEERROR', e.message.slice(0, 200)));
  page.on('dialog', (d) => { log('DIALOG', d.message().slice(0, 160)); d.accept().catch(() => {}); });
  // never leave the app for WhatsApp, payment or other outside pages during the film
  await ctx.route(/https:\/\/(wa\.me|api\.whatsapp\.com|web\.whatsapp\.com|rzp\.io|api\.razorpay\.com)\/.*/, (r) => r.abort());
  ctx.on('page', (p) => { if (p !== page) p.close().catch(() => {}); });

  if (LIVE && !fs.existsSync(path.join(OUT, 'live-state.json'))) {
    const code = fs.readFileSync(process.env.CODE_FILE, 'utf8').trim();
    await page.goto(BASE + '/handoff#code=' + code);
    await page.waitForURL((u) => !u.pathname.startsWith('/handoff'), { timeout: 30000 });
    const ls = await page.evaluate(() => Object.entries(localStorage));
    fs.writeFileSync(path.join(OUT, 'live-state.json'), JSON.stringify({ cookies: await ctx.cookies(), ls }), { mode: 0o600 });
  }

  const h = helpers(page, log);
  const cues = [];
  let failed = 0;
  for (const s of steps) {
    try { if (s.pre) await s.pre(h); } // before the line starts, e.g. opening the page it talks about
    catch (e) { failed++; log('STEP FAILED (before)', s.id, (s.say || '').slice(0, 50), '→', e.message.split('\n')[0].slice(0, 200)); }
    const start = now();
    const d = s.say ? dur[s.id] : 0;
    if (s.say) cues.push({ id: s.id, at: start, dur: d, text: s.say });
    try { if (s.do) await s.do(h); }
    catch (e) { failed++; log('STEP FAILED', s.id, (s.say || '').slice(0, 50), '→', e.message.split('\n')[0].slice(0, 200)); }
    const left = start + d + GAP + (s.hold || 0) - now();
    if (left > 0) await page.waitForTimeout(left * 1000);
  }
  await page.waitForTimeout(800);
  const total = now();
  const vid = await page.video().path();
  await ctx.close(); await browser.close();

  // ---------- 3. lay the voice at the times each step started, add subtitles ----------
  const wav = path.join(OUT, name + '.voice.wav');
  const inputs = [], filters = [];
  cues.forEach((c, i) => { inputs.push('-i', path.join(OUT, 'voice', c.id + '.wav')); filters.push(`[${i}:a]aresample=48000,adelay=${Math.round(c.at * 1000)}|${Math.round(c.at * 1000)}[a${i}]`); });
  if (cues.length) {
    const mix = cues.map((_, i) => `[a${i}]`).join('') + `amix=inputs=${cues.length}:normalize=0,apad,atrim=0:${total.toFixed(2)}[out]`;
    execFileSync('ffmpeg', ['-loglevel', 'error', '-y', ...inputs, '-filter_complex', filters.join(';') + ';' + mix, '-map', '[out]', '-ac', '2', wav]);
  }
  const ts = (x) => { const ms = Math.round(x * 1000); const p = (n, l = 2) => String(n).padStart(l, '0'); return `${p(Math.floor(ms / 3600000))}:${p(Math.floor(ms / 60000) % 60)}:${p(Math.floor(ms / 1000) % 60)},${p(ms % 1000, 3)}`; };
  const srt = path.join(OUT, name + '.srt');
  fs.writeFileSync(srt, cues.map((c, i) => `${i + 1}\n${ts(c.at)} --> ${ts(c.at + c.dur)}\n${c.text}\n`).join('\n'));
  const mp4 = path.join(OUT, name + '.mp4');
  execFileSync('ffmpeg', ['-loglevel', 'error', '-y', '-i', vid, ...(cues.length ? ['-i', wav] : []), '-i', srt,
    '-map', '0:v', ...(cues.length ? ['-map', '1:a'] : []), '-map', (cues.length ? '2' : '1') + ':s',
    '-c:v', 'libx264', '-preset', 'medium', '-crf', '20', '-pix_fmt', 'yuv420p', '-r', '25', '-c:a', 'aac', '-b:a', '160k', '-c:s', 'mov_text', '-metadata:s:s:0', 'language=eng',
    '-movflags', '+faststart', mp4]);
  log(`DONE ${name}: ${total.toFixed(0)} s, ${cues.length} lines, ${failed} steps failed → ${mp4}`);
})().catch((e) => { log('FATAL', e.stack); process.exit(1); });

// ---------- the actions a chapter can use ----------
function helpers(page, log) {
  const sleep = (ms) => page.waitForTimeout(ms);
  // text on the page itself first (not the side menu), else anywhere
  const loc = async (t) => { if (typeof t !== 'string') return t; const m = page.locator('main').getByText(t, { exact: false }); return (await m.count()) ? m.first() : page.getByText(t, { exact: false }).first(); };
  const moveTo = async (l) => {
    await l.scrollIntoViewIfNeeded({ timeout: 8000 }).catch(() => {});
    const b = await l.boundingBox({ timeout: 8000 });
    if (!b) throw new Error('not on screen');
    const x = b.x + Math.min(b.width / 2, 60), y = b.y + b.height / 2;
    await page.mouse.move(x, y, { steps: 22 });
    return { x, y, b };
  };
  const h = {
    page, sleep,
    async go(p, wait = 2500) {
      // the live app can hang on its sign-in loading screen: reload until the page is really there
      for (let i = 0; i < 4; i++) {
        await page.goto(BASE + p, { waitUntil: 'domcontentloaded' }); await page.waitForLoadState('networkidle', { timeout: 12000 }).catch(() => {});
        const stuck = page.getByText(/Synching Minimal Stroke identity/i);
        let ok = false; for (let t = 0; t < 20; t++) { if (!(await stuck.count().catch(() => 0))) { ok = true; break; } await sleep(500); }
        if (ok) break; log('RELOAD (stuck loading)', p);
      }
      await sleep(wait); await h.skipTour(); },
    async skipTour() { for (const t of ['Skip the tour', 'Got it']) { const b = page.getByText(t, { exact: true }); if (await b.count().catch(() => 0)) await b.first().click({ timeout: 2000 }).catch(() => {}); } },
    async click(t, after = 900) { const l = typeof t === 'string' ? page.getByRole('button', { name: t }).or(page.getByRole('link', { name: t })).first() : t; await moveTo(l); await sleep(250); await l.click({ timeout: 8000 }); await sleep(after); },
    async clickText(t, after = 900) { const l = await loc(t); await moveTo(l); await sleep(250); await l.click({ timeout: 8000 }); await sleep(after); },
    async type(l, text, after = 400) { if (typeof l === 'string') l = page.locator(l).first(); await moveTo(l); await l.click({ timeout: 8000 }); await l.fill(''); await l.pressSequentially(String(text), { delay: 55 }); await sleep(after); },
    async select(l, value, after = 600) { if (typeof l === 'string') l = page.locator(l).first(); await moveTo(l); await l.selectOption(value); await sleep(after); },
    async point(t, after = 600) { await moveTo(await loc(t)); await sleep(after); },
    async spot(t, ms = 2600) {
      const l = await loc(t); await l.scrollIntoViewIfNeeded({ timeout: 8000 }).catch(() => {}); const b = await l.boundingBox({ timeout: 8000 }); if (!b) throw new Error('nothing to show for ' + t);
      await page.mouse.move(b.x + b.width - 12, b.y + b.height / 2, { steps: 20 });
      await page.evaluate(({ x, y, w, hh, ms }) => { const d = document.createElement('div'); d.className = '__spot'; Object.assign(d.style, { left: x - 8 + 'px', top: y - 8 + 'px', width: w + 16 + 'px', height: hh + 16 + 'px' }); document.documentElement.appendChild(d); setTimeout(() => d.remove(), ms); }, { x: b.x, y: b.y, w: b.width, hh: b.height, ms });
      await sleep(Math.min(ms, 1200));
    },
    async scroll(px, ms = 1400) { await page.mouse.move(1050, 520, { steps: 10 }); const n = 14; for (let i = 0; i < n; i++) { await page.mouse.wheel(0, px / n); await sleep(ms / n); } },
    async top() { await page.evaluate(() => window.scrollTo({ top: 0, behavior: 'smooth' })); await sleep(600); },
    async banner(title, sub = '', ms = 5000) { await page.evaluate(({ title, sub, ms }) => { document.querySelectorAll('.__banner').forEach((x) => x.remove()); const d = document.createElement('div'); d.className = '__banner'; d.innerHTML = title + (sub ? '<small>' + sub + '</small>' : ''); document.documentElement.appendChild(d); setTimeout(() => d.remove(), ms); }, { title, sub, ms }); },
    async card(title, sub = '', kicker = '') { // full-screen title card
      await page.setContent(`<html><body style="margin:0;height:100vh;display:flex;flex-direction:column;justify-content:center;padding:0 140px;background:#121316;color:#fff;font-family:Manrope,system-ui,sans-serif">
        <div style="color:#e8452c;font-weight:800;letter-spacing:.18em;font-size:22px;text-transform:uppercase">${kicker}</div>
        <div style="font-size:84px;font-weight:800;line-height:1.05;margin:18px 0 24px">${title}</div>
        <div style="font-size:30px;opacity:.75;max-width:1100px">${sub}</div>
        <div style="position:absolute;bottom:60px;left:140px;font-size:20px;opacity:.5">Minimal Stroke OS · Minimal Stroke Studio Pvt. Ltd.</div></body></html>`);
    },
    log,
    // remember demo ids between chapters (one live session records them one after another)
    state: (() => { const f = path.join(OUT, 'state.json'); const st = fs.existsSync(f) ? JSON.parse(fs.readFileSync(f, 'utf8')) : {}; return new Proxy(st, { set(t, k, v) { t[k] = v; fs.writeFileSync(f, JSON.stringify(t, null, 1)); return true; } }); })(),
    // pick a finish in the swatch library: search, then the first swatch shown
    async swatch(slot, search, setNo = 0) {
      const sel = page.locator('select:has(option:text("+ Another material…"))').nth(setNo);
      await moveTo(sel); await sel.selectOption(slot); await sleep(1200);
      const q = page.locator('input[placeholder="Search name, code or maker…"]');
      if (search) { await q.pressSequentially(search, { delay: 60 }); await sleep(1500); }
      let tiles = q.locator('xpath=ancestor::div[2]').locator('button').filter({ hasNotText: /^(Clear|Close)$/ });
      if (search && !(await tiles.count())) { await q.fill(''); await sleep(1200); tiles = q.locator('xpath=ancestor::div[2]').locator('button').filter({ hasNotText: /^(Clear|Close)$/ }); }
      const t = tiles.first(); await moveTo(t); await sleep(300); await t.click(); await sleep(1000);
    },
  };
  return h;
}

// ---------- rehearsal sign-in: requests go to the local test database as a test person ----------
async function localAuth(ctx, uid) {
  const SECRET = 'local-test-secret-that-is-at-least-32-chars';
  const b64 = (o) => Buffer.from(JSON.stringify(o)).toString('base64url');
  const hd = b64({ alg: 'HS256', typ: 'JWT' }), pl = b64({ sub: uid, role: 'authenticated', exp: Math.floor(Date.now() / 1000) + 14400 });
  const token = `${hd}.${pl}.${crypto.createHmac('sha256', SECRET).update(`${hd}.${pl}`).digest('base64url')}`;
  await ctx.addInitScript(([uid, token]) => {
    localStorage.setItem('sb-example-auth-token', JSON.stringify({ access_token: token, refresh_token: 'r', token_type: 'bearer', expires_in: 14400, expires_at: Math.floor(Date.now() / 1000) + 14400, user: { id: uid, email: 'u@example.test', aud: 'authenticated', role: 'authenticated' } }));
  }, [uid, token]);
  await ctx.route('https://example.supabase.co/**', async (route) => {
    const req = route.request(); const url = new URL(req.url());
    const cors = { 'access-control-allow-origin': '*', 'access-control-allow-headers': '*', 'access-control-expose-headers': 'content-range' };
    if (req.method() === 'OPTIONS') return route.fulfill({ status: 204, headers: cors });
    if (!url.pathname.startsWith('/rest/v1/')) return route.fulfill({ status: 200, headers: cors, contentType: 'application/json', body: url.pathname.startsWith('/storage/') ? '[]' : JSON.stringify({ id: uid, aud: 'authenticated', role: 'authenticated' }) });
    const headers = { 'content-type': req.headers()['content-type'] || 'application/json', accept: req.headers()['accept'] || '*/*', prefer: req.headers()['prefer'] || '', range: req.headers()['range'] || '', authorization: 'Bearer ' + token };
    const r = await fetch('http://localhost:3002' + url.pathname.slice(8) + url.search, { method: req.method(), headers, body: ['GET', 'HEAD'].includes(req.method()) ? undefined : req.postData() });
    const out = { ...cors }; for (const k of ['content-type', 'content-range']) { const v = r.headers.get(k); if (v) out[k] = v; }
    return route.fulfill({ status: r.status, headers: out, body: Buffer.from(await r.arrayBuffer()) });
  });
}
