// The page watch (bats-lang/pwa#230): the preload gen-pwa test supplies, run
// against a stand-in playwright-core and @playwright/test, so each outcome is
// played without a browser: a page that does not answer (the pause, and the
// profile when it does not pause), a test near its timeout, and each part
// failing (no DevTools session, a directory that cannot be written, a launch
// that cannot be watched, no playwright-core at all).
// usage: PWA_WATCH=<the watch.cjs gen-pwa test wrote> node --test tests/test-command/watch.test.mjs
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { mkdtempSync, mkdirSync, writeFileSync, readdirSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

const WATCH = process.env.PWA_WATCH;
if (!WATCH) throw new Error('PWA_WATCH names the preload gen-pwa test wrote');

const CORE = `
class BrowserType { async launch() { return globalThis.__browser; } name() { return 'chromium'; } }
if (process.env.FREEZE_PROTO) Object.freeze(BrowserType.prototype);
exports.chromium = new BrowserType();
`;
const PLAYWRIGHT_TEST = `
exports.test = { info() { if (process.env.NO_INFO) throw new Error('outside a test'); return { testId: 't1', titlePath: ['a.spec.js', 'the test'], project: { name: 'desktop' }, timeout: Number(process.env.TEST_TIMEOUT), tags: (process.env.TAGS || '').split(',').filter(Boolean) }; } };
`;
// the driver launches, waits for an evidence file (or ends after WAIT_MS), and says what launch returned
const DRIVER = `
if (process.env.NO_CORE_NEEDED) { console.log('ran unchanged'); process.exit(0); }
const { EventEmitter } = require('events');
const fs = require('fs');
const mode = process.env.MODE;
// keyword: the stand-in's clock (pwa#419): every timer and Date of this process, the watch's too, is node:test's mock. It moves
// 50 ms at a time, and what a move sets off gets a whole turn of the event loop before the next, so no speed of the machine
// changes an order. In MODE held it stands still: the test holds that step open
const { mock } = require('node:test');
mock.timers.enable({ apis: ['setTimeout', 'setInterval', 'Date'], now: Date.now() });
const turn = () => { mock.timers.tick(50); setImmediate(() => setImmediate(turn)); };
if (mode !== 'held') setImmediate(turn);
const counts = { sessions: 0, enable: 0 };
const scene = { paused: false, resumes: 0 };
// pwa#377: each Debugger method the watch sent, with the ms since the driver started
const begun = Date.now(); const debuggerSent = [];
// pwa#400 (MODE held): the answer of Debugger.enable waits on a gate the test opens through stdin, and order
// is what happened, in order: the enable sent, its answer, the page's navigation
const order = []; let release; const gate = new Promise((resolve) => { release = resolve; });
if (mode === 'held') process.stdin.once('data', () => release());
const answered = gate.then(() => { order.push('Debugger.enable answered'); return {}; });
// quire#1532: what Playwright's session sends of an Input command, on the prototype every session of a browser has; an answer
// is one the page gives, and in MODE input-in-flight it gives none; a paused page drops the command and answers it. MODE no-wire: a Playwright whose session cannot be reached
// Target.getTargetInfo is the browser's own answer, given whatever the page does
class Wire {
  constructor(target, opener, canAccessOpener) { this.target = target; this.opener = opener; this.canAccessOpener = Boolean(canAccessOpener); }
  async send(method) {
    if (method === 'Target.getTargetInfo') return { targetInfo: { targetId: this.target, canAccessOpener: this.canAccessOpener, ...(this.opener ? { openerId: this.opener } : {}) } };
    if (this.target !== 'page') { order.push(method + ' sent to the ' + this.target); return mode === 'other-in-flight' ? new Promise(() => {}) : {}; }
    order.push(method + (scene.paused ? ' dropped by the paused page' : ' sent')); return mode === 'input-in-flight' ? new Promise(() => {}) : {};
  }
}
const wire = new Wire('page'), otherWire = new Wire('other page'), popupWire = new Wire('popup', 'page', mode !== 'noopener');
const stuck = ['two-pages', 'noopener'].includes(mode);
const press = () => { order.push('a key pressed'); wire.send('Input.dispatchKeyEvent', {}); };
const session = Object.assign(new EventEmitter(), {
  ...(mode === 'no-wire' ? {} : { _connection: { toImpl: () => ({ _session: new Wire('page') }) } }),
  send: async (method) => {
    if (method.startsWith('Debugger.')) debuggerSent.push({ method, ms: Date.now() - begun });
    // a page busy in one long task does not answer Debugger.enable (measured on bats-lang/pwa#377)
    // MODE withdrawn: the first pause is not taken and the second is; MODE withdrawn-silent: the second enable is not answered
    if (method === 'Debugger.enable' && mode === 'withdrawn-silent' && counts.enable) return new Promise(() => {});
    if (method === 'Debugger.pause' && mode === 'withdrawn' && counts.enable > 1) setImmediate(() => session.emit('Debugger.paused', { reason: 'other', callFrames: [{ functionName: 'later', url: 'http://x/a.js', location: { scriptId: '1', lineNumber: 3, columnNumber: 4 } }] }));
    // MODE two-pages, and noopener, whose popup has an opener it cannot script: the page does not answer Debugger.disable until the keys to it, to its popup and to the other page
    // were pressed and everything that does not wait for it has gone
    if (method === 'Debugger.disable' && stuck) return new Promise((resolve) => {
      for (const to of [wire, popupWire, otherWire]) to.send('Input.dispatchKeyEvent', {});
      setImmediate(() => { order.push(method + ' answered'); resolve({}); });
    });
    if (method === 'Debugger.enable' && mode === 'enable-unanswered') return new Promise(() => {});
    if (method === 'Debugger.enable' && mode === 'held') { counts.enable += 1; order.push('Debugger.enable sent'); console.log('enable sent'); return answered; }
    if (method === 'Debugger.enable') counts.enable += 1;
    if (method === 'Debugger.pause' && mode.startsWith('input-')) { order.push('Debugger.pause sent'); if (mode === 'input-in-pause') setImmediate(() => { scene.paused = true; press(); }); else press(); }
    if (['Debugger.resume', 'Debugger.disable'].includes(method) && mode.startsWith('input-')) return new Promise((resolve) => { setImmediate(() => { scene.paused = false; order.push(method + ' answered'); resolve({}); }); });
    if (method === 'Debugger.pause' && ['frames', 'input-in-pause', 'other-in-flight'].includes(mode)) setImmediate(() => session.emit('Debugger.paused', { reason: 'other', callFrames: [{ functionName: 'loop', url: 'http://x/a.js', location: { scriptId: '1', lineNumber: 3, columnNumber: 4 } }] }));
    // a page that runs no script while the pause is waited for (3 s) and the profile is taken (2 s), and
    // runs script 4 s after the pause was asked for: the pause fires then, in the profile's window
    if (method === 'Debugger.pause' && mode === 'late-script') setTimeout(() => { scene.paused = true; session.emit('Debugger.paused', { reason: 'other', callFrames: [] }); }, 4000);
    if (method === 'Debugger.resume') { scene.paused = false; scene.resumes += 1; }
    if (method === 'Profiler.stop') return { profile: { nodes: [{ callFrame: { functionName: 'busy', url: 'u', lineNumber: 0, columnNumber: 0 }, hitCount: 9 }, { callFrame: { functionName: 'idle', url: 'u', lineNumber: 1, columnNumber: 0 }, hitCount: 1 }] } };
    return {};
  },
});
const page = Object.assign(new EventEmitter(), {
  isClosed: () => false, url: () => 'http://x/', goto: async () => { order.push('navigation'); },
  evaluate: () => (process.env.ANSWERS ? Promise.resolve(1) : new Promise(() => {})),
  probe: () => !scene.paused,
  context: () => ({ newCDPSession: async () => { counts.sessions += 1; if (mode === 'no-session') throw new Error('no session for you'); return session; } }),
});
const early = process.env.EARLY === '1';
const browser = Object.assign(new EventEmitter(), {
  browserType: () => (mode === 'bad-browser' ? null : { name: () => 'chromium' }),
  contexts: () => (early ? [] : [{ pages: () => [page] }]),
});
if (early) browser.newContext = async () => Object.assign(new EventEmitter(), { pages: () => [] });
// OPEN: the page reaches the test as Playwright's page fixture gives it, by newPage of a new context
const opened = Object.assign(new EventEmitter(), { pages: () => [], newPage: async () => { opened.emit('page', page); return page; } });
if (process.env.OPEN === '1') { browser.contexts = () => []; browser.newContext = async () => opened; }
if (mode === 'one-client') {
  // the routes by which the watch reaches a spinning page (ROUTES: both, page, scans); newContext is
  // defined before launch returns, which is when the preload wraps it (a later assignment would replace the wrapper)
  const routes = process.env.ROUTES;
  const scanned = Object.assign(new EventEmitter(), { pages: () => [page] });
  // the context newContext makes keeps no page in pages(), so only its page event can reach the page
  browser.contexts = () => (routes === 'page' ? [] : [scanned]);
  if (routes !== 'scans') browser.newContext = async () => opened;
}
globalThis.__browser = browser;
(async () => {
  const launched = await require('playwright-core').chromium.launch();
  console.log('launched ' + (launched === browser));
  if (mode === 'one-client') {
    if (process.env.ROUTES !== 'scans') {
      const made = await launched.newContext();
      await made.newPage();
      await made.newPage();
    }
    await new Promise((r) => setTimeout(r, 3000));
    console.log('counts ' + JSON.stringify(counts));
    process.exit(0);
  }
  if (process.env.OPEN === '1') { await (await launched.newContext()).newPage(); await page.goto('http://x/'); if (mode === 'input-in-flight') press();
    if (mode === 'other-in-flight') otherWire.send('Input.dispatchKeyEvent', {});
    // the popup is a page of its own, which the watch sees as it is made
    if (stuck) { const popup = Object.assign(new EventEmitter(), page, { evaluate: () => Promise.resolve(1), context: () => ({ newCDPSession: async () => Object.assign(new EventEmitter(), { _connection: { toImpl: () => ({ _session: popupWire }) }, send: async () => ({}) }) }) }); opened.emit('page', popup); } }
  if (mode === 'held') { await answered; console.log('order ' + JSON.stringify(order)); process.exit(0); }
  if (early) {
    // a page is created and writes at once, before any scan could have seen it
    const context = await launched.newContext();
    context.emit('page', page);
    page.emit('console', { type: () => 'log', text: () => 'written at creation' });
    page.emit('request', { method: () => 'GET', url: () => 'http://x/slow' });
  }
  const dir = process.env.PWA_TEST_EVIDENCE_DIR;
  const end = Date.now() + Number(process.env.WAIT_MS);
  while (Date.now() < end) {
    let found = false;
    try { found = fs.readdirSync(dir).length >= Number(process.env.FILES || 1); } catch (e) { /* not made yet */ }
    if (found) break;
    await new Promise((r) => setTimeout(r, 200));
  }
  await new Promise((r) => setTimeout(r, 300));
  if (mode === 'late-script') console.log('answers ' + page.probe() + ' resumes ' + scene.resumes);
  console.log('debugger sent ' + JSON.stringify(debuggerSent));
  console.log('order ' + JSON.stringify(order));
  process.exit(0);
})();
`;

function play(env, { withCore = true, withTest = true, requires = 1, onOut = () => {} } = {}) {
  const root = mkdtempSync(join(tmpdir(), 'pwa-watch-'));
  mkdirSync(join(root, 'node_modules', 'playwright-core'), { recursive: true });
  mkdirSync(join(root, 'node_modules', '@playwright', 'test'), { recursive: true });
  if (withCore) writeFileSync(join(root, 'node_modules', 'playwright-core', 'index.js'), CORE);
  if (withTest) writeFileSync(join(root, 'node_modules', '@playwright', 'test', 'index.js'), PLAYWRIGHT_TEST);
  writeFileSync(join(root, 'driver.cjs'), DRIVER);
  const evidence = join(root, 'evidence');
  return new Promise((resolve) => {
    const child = spawn(process.execPath, [...Array(requires).fill(['--require', WATCH]).flat(), 'driver.cjs'], {
      cwd: root, env: { ...process.env, PWA_TEST_EVIDENCE_DIR: evidence, WAIT_MS: '20000', ...env },
    });
    let out = ''; let err = '';
    child.stdout.on('data', (d) => { out += d; onOut(out, child); });
    child.stderr.on('data', (d) => { err += d; });
    child.on('close', (code) => {
      let files = [];
      try { files = readdirSync(evidence).sort(); } catch (e) { /* none */ }
      const read = (name) => JSON.parse(readFileSync(join(evidence, name), 'utf8'));
      resolve({ code, out, err, files, read, done: () => rmSync(root, { recursive: true, force: true }) });
    });
  });
}

test('a page that does not answer: the pause frames, the history and the load, one line printed', async () => {
  const r = await play({ MODE: 'frames' });
  assert.equal(r.code, 0);
  assert.match(r.out, /launched true/);
  assert.equal(r.files.length, 1);
  assert.match(r.files[0], /^desktop-a\.spec\.js-the-test-1\.json$/);
  const body = r.read(r.files[0]);
  assert.match(body.reason, /did not answer an evaluate within 5 s/);
  assert.equal(body.pause.frames[0].function, 'loop');
  assert.equal(body.pause.frames[0].url, 'http://x/a.js');
  assert.equal(body.pause.frames[0].line, 4);
  assert.equal(body.url, 'http://x/');
  assert.ok(Array.isArray(body.history.console) && Array.isArray(body.history.inFlight));
  assert.ok(Array.isArray(body.runnerLoad.now.loadavg));
  assert.match(r.err, /gen-pwa test: hang evidence: .*desktop-a\.spec\.js-the-test-1\.json \(page did not answer/);
  r.done();
});

test('a page that writes at once is recorded from its creation', async () => {
  const r = await play({ MODE: 'frames', EARLY: '1' });
  const body = r.read(r.files[0]);
  assert.equal(body.history.console[0].text, 'written at creation');
  assert.equal(body.history.inFlight[0].url, 'http://x/slow');
  assert.ok(body.history.inFlight[0].ageMs >= 0);
  r.done();
});

test('a page that does not pause: a profile, most samples first', async () => {
  const r = await play({ MODE: 'profile' });
  const body = r.read(r.files[0]);
  assert.match(body.pause, /^not available: no pause within 3000 ms/);
  assert.equal(body.profile.top[0].where, 'busy u:1:1');
  assert.equal(body.profile.top[0].samples, 9);
  r.done();
});

test('a test near its timeout is captured though its page answers', async () => {
  const r = await play({ MODE: 'frames', ANSWERS: '1', TEST_TIMEOUT: '6000' });
  assert.equal(r.files.length, 1);
  assert.match(r.read(r.files[0]).reason, /test is within \d+ s of its timeout/);
  r.done();
});

test('injected: no DevTools session is said, and the capture is still written', async () => {
  const r = await play({ MODE: 'no-session' });
  const body = r.read(r.files[0]);
  assert.match(body.pause, /^not available: no session for you/);
  assert.ok(body.history && body.runnerLoad);
  r.done();
});

test('injected: a directory that cannot be written is said, and launch still returns the browser', async () => {
  const r = await play({ MODE: 'frames', PWA_TEST_EVIDENCE_DIR: '/dev/null/evidence', WAIT_MS: '9000' });
  assert.match(r.out, /launched true/);
  assert.match(r.err, /hang evidence not available: cannot write \/dev\/null\/evidence\//);
  r.done();
});

test('injected: a browser that cannot be watched is said, and launch still returns it', async () => {
  const r = await play({ MODE: 'bad-browser', WAIT_MS: '1000' });
  assert.match(r.out, /launched true/);
  assert.match(r.err, /hang evidence not available: /);
  assert.equal(r.files.length, 0);
  r.done();
});

test('no playwright-core: the preload says why it cannot arm, and the process runs as it would', async () => {
  const r = await play({ MODE: 'frames', WAIT_MS: '500', NO_CORE_NEEDED: '1' }, { withCore: false });
  assert.equal(r.code, 0);
  assert.match(r.out, /^ran unchanged/);
  assert.match(r.err, /gen-pwa test: hang evidence not available: Cannot find module 'playwright-core'/);
  r.done();
});

test('injected: a launch that cannot be wrapped is said, and launch still returns the browser', async () => {
  const r = await play({ MODE: 'frames', FREEZE_PROTO: '1', WAIT_MS: '500' });
  assert.equal(r.code, 0);
  assert.match(r.out, /launched true/);
  assert.match(r.err, /gen-pwa test: hang evidence not available: Cannot define property __pwaEvidence/);
  assert.equal(r.files.length, 0);
  r.done();
});

test('no evidence directory in the environment: launch is not wrapped', async () => {
  const r = await play({ MODE: 'frames', PWA_TEST_EVIDENCE_DIR: '', WAIT_MS: '7000' });
  assert.match(r.out, /launched true/);
  assert.equal(r.files.length, 0);
  assert.doesNotMatch(r.err, /gen-pwa test/);
  r.done();
});

// pwa#289: the preload is the one DevTools client of a page, so a second watch (quire's own
// stall-capture.js) stands down; the lines printed are what check.yml's job shows. The two controls
// each reach the page by one route only, so a route that does not reach track fails its own test.
async function oneClient(routes, how) {
  const r = await play({ MODE: 'one-client', ROUTES: routes, WAIT_MS: '4000' }, { requires: 2 });
  assert.equal(r.code, 0);
  const counts = JSON.parse(/^counts (.*)$/m.exec(r.out)[1]);
  // pwa#400: a page the scans alone find never went through newPage, so its debugger stays off until a capture
  assert.deepEqual(counts, { sessions: 1, enable: routes === 'scans' ? 0 : 1 });
  console.log(`one DevTools client: Debugger.enable sent ${counts.enable} time for 1 spinning page${how} (${counts.sessions} session)`);
  r.done();
}

test('exactly one DevTools client arms a spinning page, however the page is reached', async () => {
  await oneClient('both', '');
});

test('the context page event alone arms a spinning page once', async () => {
  await oneClient('page', ' reached by the page event alone');
});

test('the scans alone arm a spinning page once', async () => {
  await oneClient('scans', ' reached by the scans alone');
});

// pwa#329: a pause the preload asked for and did not get while the page ran no script is not left
// pending: the page's script starts after the wait ended (in the profile's window), the pause fires
// then, and the page must answer a probe afterwards; the line is what check.yml's job shows
test('a page that runs script only after the pause wait is not left paused', async () => {
  const r = await play({ MODE: 'late-script', WAIT_MS: '30000' });
  assert.equal(r.code, 0);
  const body = r.read(r.files[0]);
  assert.match(body.pause, /^not available: no pause within 3000 ms/);
  const answered = /^answers (true|false) resumes (\d+)$/m.exec(r.out);
  assert.ok(answered, r.out);
  console.log(`page answers a probe after its script started: ${answered[1] === 'true' ? 'yes' : 'no'} (${answered[2]} resume)`);
  assert.equal(answered[1], 'true');
  r.done();
});

// pwa#377: the debugger is on from a page's creation (V8 then runs every wasm function in its
// debugging tier) except in a test tagged @serial, whose page gets it only for a capture, then off
const sentOf = (out) => JSON.parse(/^debugger sent (.*)$/m.exec(out)[1]);

test('an untagged test: the debugger is on from the page creation', async () => {
  const r = await play({ MODE: 'frames', OPEN: '1' });
  const sent = sentOf(r.out);
  assert.equal(sent[0].method, 'Debugger.enable');
  assert.ok(sent[0].ms < 2000, JSON.stringify(sent));
  assert.equal(r.read(r.files[0]).debugger, 'on before newPage returned the page (bats-lang/pwa#400)');
  assert.ok(!sent.some((s) => s.method === 'Debugger.disable'), JSON.stringify(sent));
  r.done();
});

test('a test tagged @serial: no debugger until the capture, the frames taken, then off', async () => {
  const r = await play({ MODE: 'frames', TAGS: '@serial', OPEN: '1' });
  const sent = sentOf(r.out);
  console.log('debugger of a test tagged @serial: ' + sent.map((s) => s.method + ' at ' + s.ms + ' ms').join(', '));
  assert.deepEqual(sent.map((s) => s.method), ['Debugger.enable', 'Debugger.setBreakpointsActive', 'Debugger.pause', 'Debugger.resume', 'Debugger.disable']);
  // the capture comes when the page has not answered for 5 s
  assert.ok(sent[0].ms >= 4500, JSON.stringify(sent));
  const body = r.read(r.files[0]);
  assert.match(body.debugger, /^off from the page creation \(a test tagged @serial, bats-lang\/pwa#377\), enabled for this capture$/);
  assert.equal(body.pause.frames[0].function, 'loop');
  r.done();
});

test('a test tagged @serial whose page does not answer Debugger.enable: said, the profile taken, the debugger turned off', async () => {
  const r = await play({ MODE: 'enable-unanswered', TAGS: '@serial' });
  const body = r.read(r.files[0]);
  assert.equal(body.pause, 'not available: the debugger was off (a test tagged @serial) and Debugger.enable was not answered within 2000 ms');
  assert.equal(body.profile.top[0].where, 'busy u:1:1');
  assert.deepEqual(sentOf(r.out).map((s) => s.method), ['Debugger.enable', 'Debugger.disable']);
  r.done();
});

test('an untagged page found by the scan alone: the debugger off until the capture, then off again', async () => {
  const r = await play({ MODE: 'frames' });
  assert.deepEqual(sentOf(r.out).map((s) => s.method), ['Debugger.enable', 'Debugger.setBreakpointsActive', 'Debugger.pause', 'Debugger.resume', 'Debugger.disable']);
  assert.match(r.read(r.files[0]).debugger, /^off: a page the test did not get from newPage/);
  r.done();
});

// pwa#400 (keyword: debugger point): the held step. The answer of Debugger.enable waits on a gate this test opens
// only once the enable was sent, so a preload that lets newPage return first navigates before the answer
test('the debugger is on before the page the test opens navigates (the enable held on a gate)', async () => {
  let opened = false;
  const r = await play({ MODE: 'held', OPEN: '1' }, { onOut: (out, child) => { if (!opened && /^enable sent$/m.test(out)) { opened = true; child.stdin.end('release\n'); } } });
  const order = JSON.parse(/^order (.*)$/m.exec(r.out)[1]);
  console.log('order of a page opened by newPage: ' + order.join(', '));
  assert.deepEqual(order, ['Debugger.enable sent', 'Debugger.enable answered', 'navigation']);
  r.done();
});

// quire#1532 (keyword: input apart from the pause): a page paused in the debugger drops the input that reaches it, so a pause
// and an input exclude each other. The orders are the stand-in session's own, on the stand-in's clock
const orderOf = (out) => JSON.parse(/^order (.*)$/m.exec(out)[1]).filter((each) => each !== 'navigation');

test('a key pressed during the pause is sent once the page runs again', async () => {
  const r = await play({ MODE: 'input-in-pause', OPEN: '1' });
  assert.deepEqual(orderOf(r.out), ['Debugger.pause sent', 'a key pressed', 'Debugger.resume answered', 'Input.dispatchKeyEvent sent']);
  assert.equal(r.read(r.files[0]).pause.frames[0].function, 'loop');
  r.done();
});

test('a key pressed while a pause the page did not take is withdrawn is sent once it is', async () => {
  const r = await play({ MODE: 'input-no-pause', OPEN: '1' });
  assert.deepEqual(orderOf(r.out), ['Debugger.pause sent', 'a key pressed', 'Debugger.disable answered', 'Input.dispatchKeyEvent sent']);
  assert.match(r.read(r.files[0]).pause, /^not available: no pause within 3000 ms/);
  r.done();
});

test('a key on its way when the capture begins: no pause is asked, said, and the profile taken', async () => {
  const r = await play({ MODE: 'input-in-flight', OPEN: '1' });
  assert.deepEqual(orderOf(r.out), ['a key pressed', 'Input.dispatchKeyEvent sent']);
  const body = r.read(r.files[0]);
  assert.equal(body.pause, 'not asked: a paused page drops input, and Input.dispatchKeyEvent is not answered yet');
  assert.equal(body.profile.top[0].where, 'busy u:1:1');
  r.done();
});

test('injected: a Playwright whose input cannot be followed: no pause is asked, said, and the profile taken', async () => {
  const r = await play({ MODE: 'no-wire', OPEN: '1' });
  const body = r.read(r.files[0]);
  assert.match(body.pause, /^not asked: a paused page drops input, and the input sent to it cannot be followed: /);
  assert.equal(body.profile.top[0].where, 'busy u:1:1');
  assert.ok(!sentOf(r.out).some((s) => s.method === 'Debugger.pause'));
  r.done();
});

// The page that is paused alone keeps its input waiting, with the pages it opened that can script it, which run in its
// renderer. A page that is stuck outside script (an open alert) answers Debugger.disable only when it is let go
test('while one page does not answer, a key to another page is sent, and its own keys and its popup\'s wait', async () => {
  const r = await play({ MODE: 'two-pages', OPEN: '1' });
  const order = orderOf(r.out);
  assert.deepEqual(order.slice(0, 2), ['Input.dispatchKeyEvent sent to the other page', 'Debugger.disable answered']);
  // the page's key and the popup's are of two sessions, whose order is not kept
  assert.deepEqual(order.slice(2).sort(), ['Input.dispatchKeyEvent sent', 'Input.dispatchKeyEvent sent to the popup']);
  r.done();
});

test('a popup that cannot script its opener runs apart from it: a key to it is sent while the opener does not answer', async () => {
  const r = await play({ MODE: 'noopener', OPEN: '1' });
  const order = orderOf(r.out);
  // the popup's key and the other page's are of two sessions, whose order is not kept
  assert.deepEqual(order.slice(0, 2).sort(), ['Input.dispatchKeyEvent sent to the other page', 'Input.dispatchKeyEvent sent to the popup']);
  assert.deepEqual(order.slice(2), ['Debugger.disable answered', 'Input.dispatchKeyEvent sent']);
  r.done();
});

test('a key on its way to another page does not keep the pause of this one back', async () => {
  const r = await play({ MODE: 'other-in-flight', OPEN: '1' });
  assert.equal(r.read(r.files[0]).pause.frames[0].function, 'loop');
  r.done();
});

test('a capture after a pause was withdrawn turns the debugger on again, takes the frames, and turns it off', async () => {
  const r = await play({ MODE: 'withdrawn', OPEN: '1', TEST_TIMEOUT: '18000', FILES: '2' });
  assert.deepEqual(sentOf(r.out).map((s) => s.method.replace('Debugger.', '')), ['enable', 'setBreakpointsActive', 'pause', 'disable', 'enable', 'setBreakpointsActive', 'pause', 'resume', 'disable']);
  const [first, second] = r.files.map(r.read);
  assert.match(first.pause, /^not available: no pause within 3000 ms/);
  assert.equal(second.debugger, 'off since an earlier capture withdrew its pause, enabled for this capture');
  assert.equal(second.pause.frames[0].function, 'later');
  r.done();
});

test('a capture after a pause was withdrawn whose Debugger.enable is not answered says why the debugger was off', async () => {
  const r = await play({ MODE: 'withdrawn-silent', OPEN: '1', TEST_TIMEOUT: '18000', FILES: '2' });
  assert.equal(r.read(r.files[1]).pause, 'not available: the debugger was off (an earlier capture withdrew its pause) and Debugger.enable was not answered within 2000 ms');
  r.done();
});
