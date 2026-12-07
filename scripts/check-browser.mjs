#!/usr/bin/env node
// Opens pages in a headless Google Chrome (logged in), and per page records:
//   - JavaScript errors and console errors, files that fail to load (404 ...)
//   - phone size (375 px wide): does the page need sideways scrolling, and how wide is it
//   - basic accessibility: form fields without a label, images without alt text,
//     text with too little colour contrast (WCAG AA: 4.5:1, 3:1 for large text)
// No npm packages: talks to Chrome over its DevTools protocol (Node 22+ has WebSocket built in).
//
// Usage: node scripts/check-browser.mjs pages.txt out.jsonl [desktop|phone]
//   pages.txt: one path per line (LIST_PAGES=1 scripts/check-forms.py 3 > pages.txt)
//   CHECK_USER=<username> to log in as someone else than admin (needs the test password, local only)
// Reads MOR_TEST_ADMIN_PASSWORD from .env. Local test copy only.
import { readFileSync, writeFileSync, appendFileSync, mkdtempSync } from 'node:fs';
import { spawn } from 'node:child_process';
import { tmpdir } from 'node:os';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..');
const BASE = process.env.BASE || 'http://localhost:3000';
const USER = process.env.CHECK_USER || 'admin';
const [pagesFile, outFile, mode = 'desktop'] = process.argv.slice(2);
if (!pagesFile || !outFile) { console.error('usage: check-browser.mjs pages.txt out.jsonl [desktop|phone]'); process.exit(1); }
const env = readFileSync(join(ROOT, '.env'), 'utf8');
const PASSWORD = (env.match(/^MOR_TEST_ADMIN_PASSWORD=(.*)$/m) || [])[1]?.trim().replace(/^["']|["']$/g, '');
if (!PASSWORD) { console.error('MOR_TEST_ADMIN_PASSWORD missing in .env'); process.exit(1); }
const CHROME = process.env.CHROME || '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
const PORT = 9333 + Math.floor(Math.random() * 500);
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

const chrome = spawn(CHROME, ['--headless=new', `--remote-debugging-port=${PORT}`, '--no-first-run',
  '--no-default-browser-check',
  // CHROME_EXTRA='--ignore-certificate-errors' for the HTTPS test copy (Caddy's local certificate)
  ...(process.env.CHROME_EXTRA || '').split(' ').filter(Boolean), `--user-data-dir=${mkdtempSync(join(tmpdir(), 'morchk-'))}`, 'about:blank'],
{ stdio: 'ignore' });
process.on('exit', () => chrome.kill());

let wsUrl;
for (let i = 0; i < 50 && !wsUrl; i++) {
  try { wsUrl = (await (await fetch(`http://127.0.0.1:${PORT}/json/list`)).json()).find((t) => t.type === 'page')?.webSocketDebuggerUrl; } catch { await sleep(200); }
}
if (!wsUrl) { console.error('Chrome did not start'); process.exit(1); }
const ws = new WebSocket(wsUrl);
await new Promise((r) => ws.addEventListener('open', r));
let nextId = 1; const waiting = new Map(); const listeners = [];
ws.addEventListener('message', (ev) => {
  const m = JSON.parse(ev.data);
  if (m.id && waiting.has(m.id)) { waiting.get(m.id)(m); waiting.delete(m.id); } else listeners.forEach((f) => f(m));
});
const send = (method, params = {}) => new Promise((resolve) => { const id = nextId++; waiting.set(id, resolve); ws.send(JSON.stringify({ id, method, params })); });
const evaluate = async (expression) => (await send('Runtime.evaluate', { expression, awaitPromise: true, returnByValue: true })).result?.result?.value;

let problems = [];
listeners.push((m) => {
  if (m.method === 'Runtime.exceptionThrown') {
    const d = m.params.exceptionDetails;
    problems.push({ kind: 'js', text: (d.exception?.description || d.text || '').split('\n')[0], at: `${d.url || ''}:${d.lineNumber}` });
  } else if (m.method === 'Runtime.consoleAPICalled' && m.params.type === 'error') {
    problems.push({ kind: 'console', text: m.params.args.map((a) => a.value ?? a.description ?? '').join(' ').slice(0, 300) });
  } else if (m.method === 'Log.entryAdded' && m.params.entry.level === 'error' && !/unload is not allowed/.test(m.params.entry.text)) {
    // ("unload is not allowed": Chrome phasing out an old page event that the 2012 libraries use; not an error users see)
    problems.push({ kind: m.params.entry.source === 'network' ? 'file' : 'log', text: m.params.entry.text.slice(0, 200), at: m.params.entry.url || '' });
  }
});
let loaded = false;
listeners.push((m) => { if (m.method === 'Page.loadEventFired') loaded = true; });
for (const d of ['Page', 'Runtime', 'Log']) await send(`${d}.enable`);
// Old pages pop up alert()/confirm() boxes; answer them so the page does not hang.
listeners.push((m) => { if (m.method === 'Page.javascriptDialogOpening') { problems.push({ kind: 'dialog', text: m.params.message.slice(0, 200) }); send('Page.handleJavaScriptDialog', { accept: false }); } });

async function open(path) {
  loaded = false;
  await send('Page.navigate', { url: BASE + path });
  for (let i = 0; i < 300 && !loaded; i++) await sleep(100);
  await sleep(1200); // let page scripts and first AJAX calls run
}

if (mode === 'desktop') await send('Emulation.setDeviceMetricsOverride', { width: 1366, height: 768, deviceScaleFactor: 1, mobile: false });
if (mode === 'phone') {
  await send('Emulation.setDeviceMetricsOverride', { width: 375, height: 812, deviceScaleFactor: 2, mobile: true });
  await send('Emulation.setTouchEmulationEnabled', { enabled: true });
}

// log in
await open('/callc/login');
await evaluate(`(() => { const f = document.querySelector('form'); f.querySelector('[name="login[username]"]').value = ${JSON.stringify(USER)};
  f.querySelector('[name="login[psw]"]').value = ${JSON.stringify(PASSWORD)}; f.submit(); })()`);
await sleep(3000);
if (!(await evaluate('/logout/.test(document.body.innerHTML)'))) { console.error('login failed'); process.exit(1); }

// Checks run inside the page.
const PAGE_CHECKS = `(() => {
  const vis = (el) => { const r = el.getBoundingClientRect(); const s = getComputedStyle(el); return r.width > 0 && r.height > 0 && s.visibility !== 'hidden' && s.display !== 'none'; };
  // fields without a label
  const fields = [...document.querySelectorAll('input, select, textarea')].filter((el) => !['hidden', 'submit', 'button', 'image', 'reset'].includes(el.type) && vis(el));
  const unlabelled = fields.filter((el) => !(el.labels && el.labels.length) && !el.getAttribute('aria-label') && !el.getAttribute('aria-labelledby') && !el.title && !el.placeholder);
  // images without alt (empty alt is fine: decorative)
  const imgs = [...document.querySelectorAll('img, input[type=image]')].filter((el) => vis(el) && !el.hasAttribute('alt'));
  // icon-only links/buttons with no text name at all
  const nameless = [...document.querySelectorAll('a[href], button')].filter((el) => vis(el) && !el.textContent.trim() && !el.getAttribute('aria-label') && !el.title &&
    ![...el.querySelectorAll('img')].some((i) => (i.alt || '').trim() || (i.title || '').trim()));
  // contrast
  const rgb = (c) => (c.match(/[\\d.]+/g) || []).map(Number);
  const lum = ([r, g, b]) => { const f = (v) => { v /= 255; return v <= 0.03928 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4; }; return 0.2126 * f(r) + 0.7152 * f(g) + 0.0722 * f(b); };
  const bgOf = (el) => { for (let e = el; e; e = e.parentElement) { const c = rgb(getComputedStyle(e).backgroundColor); if (c.length >= 3 && (c[3] === undefined || c[3] > 0.5)) return c; if (getComputedStyle(e).backgroundImage !== 'none') return null; } return [255, 255, 255]; };
  const low = {}; let lowCount = 0, textCount = 0;
  const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
  const done = new Set();
  for (let n; (n = walker.nextNode());) {
    const el = n.parentElement; if (!el || done.has(el) || !n.textContent.trim() || !vis(el) || ['SCRIPT', 'STYLE', 'OPTION'].includes(el.tagName)) continue;
    done.add(el); textCount++;
    const s = getComputedStyle(el); const fg = rgb(s.color); const bg = bgOf(el); if (!bg) continue;
    const L1 = lum(fg), L2 = lum(bg); const ratio = (Math.max(L1, L2) + 0.05) / (Math.min(L1, L2) + 0.05);
    const size = parseFloat(s.fontSize); const large = size >= 24 || (size >= 18.66 && +s.fontWeight >= 700);
    if (ratio < (large ? 3 : 4.5)) { lowCount++; const k = s.color + ' on rgb(' + bg.slice(0, 3).join(', ') + ') ' + ratio.toFixed(2); low[k] = (low[k] || 0) + 1; }
  }
  return {
    title: document.title, url: location.pathname + location.search,
    width: document.documentElement.scrollWidth, viewport: innerWidth,
    tiny_text: [...document.querySelectorAll('body *')].filter((e) => e.childNodes.length && [...e.childNodes].some((c) => c.nodeType === 3 && c.textContent.trim()) && parseFloat(getComputedStyle(e).fontSize) < 11 && vis(e)).length,
    fields: fields.length, unlabelled: unlabelled.length, unlabelled_ex: unlabelled.slice(0, 3).map((e) => e.name || e.id),
    img_no_alt: imgs.length, img_no_alt_ex: imgs.slice(0, 3).map((e) => (e.src || '').split('/').pop()),
    nameless_links: nameless.length, nameless_ex: nameless.slice(0, 3).map((e) => e.getAttribute('href') || e.outerHTML.slice(0, 60)),
    text_items: textCount, low_contrast: lowCount, low_contrast_top: Object.entries(low).sort((a, b) => b[1] - a[1]).slice(0, 3),
    has_viewport_meta: !!document.querySelector('meta[name=viewport]'), lang: document.documentElement.lang || '',
  };
})()`;

writeFileSync(outFile, '');
const pages = readFileSync(pagesFile, 'utf8').split('\n').map((l) => l.trim()).filter(Boolean);
let i = 0;
for (const path of pages) {
  i++;
  problems = [];
  const t0 = Date.now();
  await open(path);
  let info = {};
  try { info = (await evaluate(PAGE_CHECKS)) || {}; } catch (e) { info = { check_error: String(e) }; }
  const row = { path, mode, ms: Date.now() - t0, problems, ...info };
  if (/callc\/login/.test(info.url || '')) { console.error(`logged out at ${path}`); appendFileSync(outFile, JSON.stringify(row) + '\n'); process.exit(2); }
  appendFileSync(outFile, JSON.stringify(row) + '\n');
  const js = problems.filter((p) => p.kind === 'js' || p.kind === 'console').length;
  process.stdout.write(`${i}/${pages.length} ${path} js:${js} files:${problems.filter((p) => p.kind === 'file').length}${mode === 'phone' ? ` width:${info.width}` : ''}\n`);
}
ws.close();
process.exit(0);
