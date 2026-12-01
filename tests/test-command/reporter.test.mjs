// The evidence reporter and its preflight (bats-lang/pwa#233): the reporter gen-pwa test supplies, run
// with the page watch preloaded as in a run, against a stand-in playwright-core and @playwright/test.
// A driver plays what Playwright does (onBegin, a test, onTestEnd, onEnd) so each outcome is shown
// without a browser: the preflight passing, and failing for each part (the directory, the launch, the
// page's DevTools session, no preload); a page that froze and left a file, and one that left none.
// usage: PWA_WATCH=<watch.cjs> PWA_REPORTER=<reporter.cjs> node --test tests/test-command/reporter.test.mjs
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { mkdtempSync, mkdirSync, writeFileSync, readdirSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

const WATCH = process.env.PWA_WATCH;
const REPORTER = process.env.PWA_REPORTER;
if (!WATCH || !REPORTER) throw new Error('PWA_WATCH and PWA_REPORTER name the files gen-pwa test wrote');

const CORE = `
const { EventEmitter } = require('events');
class BrowserType {
  name() { return 'chromium'; }
  async launch(options) {
    if (process.env.LAUNCH_FAILS) throw new Error('launch refused: ' + JSON.stringify(options));
    const browser = Object.assign(new EventEmitter(), {
      browserType: () => this,
      contexts: () => [],
      close: async () => { browser.emit('disconnected'); },
    });
    browser.newContext = async () => {
      const context = Object.assign(new EventEmitter(), { pages: () => [] });
      context.newPage = async () => {
        const session = Object.assign(new EventEmitter(), { send: async () => ({}) });
        const page = Object.assign(new EventEmitter(), {
          isClosed: () => false, url: () => 'http://x/',
          evaluate: () => (globalThis.__freeze ? new Promise(() => {}) : Promise.resolve(1)),
          context: () => ({ newCDPSession: async () => { if (process.env.NO_SESSION) throw new Error('no session for you'); return session; } }),
        });
        context.emit('page', page);
        return page;
      };
      return context;
    };
    browser.newPage = async () => (await browser.newContext()).newPage();
    return browser;
  }
}
exports.chromium = new BrowserType();
`;
const PLAYWRIGHT_TEST = `
exports.test = { info() { return { testId: 't1', retry: 0, titlePath: ['a.spec.js', 'the test'], project: { name: 'desktop' }, timeout: 30000 }; } };
`;
// Playwright's order: onBegin (the first test starts after it returns), the test, onTestEnd, onEnd
const DRIVER = `
const fs = require('fs');
const Reporter = require(process.env.PWA_REPORTER);
const reporter = new Reporter();
reporter.onBegin({ projects: JSON.parse(process.env.PROJECTS) }, {});
console.log('first test');
(async () => {
  if (process.env.FREEZE) {
    globalThis.__freeze = true;
    const browser = await require('playwright-core').chromium.launch({});
    await browser.newPage();
    const end = Date.now() + Number(process.env.FREEZE_WAIT_MS || 20000);
    while (Date.now() < end && !fs.readdirSync(process.env.PWA_TEST_EVIDENCE_DIR).some((n) => n.endsWith('.json'))) await new Promise((r) => setTimeout(r, 200));
  }
  const test = { id: 't1', titlePath: () => ['', 'desktop', 'a.spec.js', 'the test'] };
  reporter.onTestEnd(test, { status: process.env.STATUS, retry: 0 });
  const result = reporter.onEnd();
  console.log('end ' + JSON.stringify(result === undefined ? null : result));
  process.exit(0);
})();
`;

function play(env, { preload = true, files = {} } = {}) {
  const root = mkdtempSync(join(tmpdir(), 'pwa-reporter-'));
  mkdirSync(join(root, 'node_modules', 'playwright-core'), { recursive: true });
  mkdirSync(join(root, 'node_modules', '@playwright', 'test'), { recursive: true });
  writeFileSync(join(root, 'node_modules', 'playwright-core', 'index.js'), CORE);
  writeFileSync(join(root, 'node_modules', '@playwright', 'test', 'index.js'), PLAYWRIGHT_TEST);
  writeFileSync(join(root, 'driver.cjs'), DRIVER);
  const evidence = join(root, 'evidence');
  mkdirSync(evidence);
  for (const [name, body] of Object.entries(files)) writeFileSync(join(evidence, name), body);
  return new Promise((resolve) => {
    const child = spawn(process.execPath, ['driver.cjs'], {
      cwd: root,
      env: {
        ...process.env, PWA_TEST_EVIDENCE_DIR: evidence, PWA_TEST_EVIDENCE_RUN: 'run-2', PWA_REPORTER: REPORTER,
        NODE_OPTIONS: preload ? `--require="${WATCH}"` : '', PROJECTS: '[{"use":{}}]', STATUS: 'timedOut', ...env,
      },
    });
    let out = ''; let err = '';
    child.stdout.on('data', (d) => { out += d; });
    child.stderr.on('data', (d) => { err += d; });
    child.on('close', (code) => resolve({ code, out, err, files: readdirSync(evidence).sort(), evidence, done: () => rmSync(root, { recursive: true, force: true }) }));
  });
}

test('the preflight passes: a real launch is armed, the first test starts, no file is left', async () => {
  const r = await play({ STATUS: 'passed' });
  assert.equal(r.code, 0, r.err);
  assert.match(r.out, /^first test$/m);
  assert.match(r.out, /^end null$/m);
  assert.deepEqual(r.files, []);
  r.done();
});

test('injected: a page whose DevTools session cannot be had is PREFLIGHT FAILED by name, before the first test', async () => {
  const r = await play({ NO_SESSION: '1' });
  assert.equal(r.code, 1);
  assert.match(r.err, /^PREFLIGHT FAILED: browser: not available: no session for you \(launch options \{\}\)$/m);
  assert.doesNotMatch(r.out, /first test/);
  console.log('preflight, DevTools session refused: ' + /^PREFLIGHT FAILED: .*$/m.exec(r.err)[0] + ' (exit ' + r.code + ', no first test)');
  r.done();
});

test('injected: a browser that cannot be launched is PREFLIGHT FAILED by name, with the launch options of the project', async () => {
  const r = await play({ LAUNCH_FAILS: '1', PROJECTS: '[{"use":{"launchOptions":{"executablePath":"/nowhere"}}}]' });
  assert.equal(r.code, 1);
  assert.match(r.err, /^PREFLIGHT FAILED: browser: launch refused: \{"executablePath":"\/nowhere"\} \(launch options \{"executablePath":"\/nowhere"\}\)$/m);
  assert.doesNotMatch(r.out, /first test/);
  r.done();
});

test('injected: a preload that did not load is PREFLIGHT FAILED by name', async () => {
  const r = await play({}, { preload: false });
  assert.equal(r.code, 1);
  assert.match(r.err, /^PREFLIGHT FAILED: browser: the preload did not wrap launch of playwright-core /m);
  assert.doesNotMatch(r.out, /first test/);
  r.done();
});

test('injected: an evidence directory that cannot be written is PREFLIGHT FAILED by name', async () => {
  const r = await play({ PWA_TEST_EVIDENCE_DIR: '/dev/null/evidence' });
  assert.equal(r.code, 1);
  assert.match(r.err, /^PREFLIGHT FAILED: evidence directory: \/dev\/null\/evidence: /m);
  assert.doesNotMatch(r.out, /first test/);
  r.done();
});

test('a project that is not Chromium is not launched by the preflight', async () => {
  const r = await play({ LAUNCH_FAILS: '1', STATUS: 'passed', PROJECTS: '[{"use":{"defaultBrowserType":"webkit"}},{"use":{"browserName":"firefox"}}]' });
  assert.equal(r.code, 0, r.err);
  assert.match(r.out, /^first test$/m);
  r.done();
});

test('a page that froze and left its file: nothing is missing', async () => {
  const r = await play({ FREEZE: '1' });
  assert.equal(r.code, 0, r.err);
  assert.match(r.out, /^end null$/m);
  assert.doesNotMatch(r.err, /EVIDENCE MISSING/);
  assert.equal(r.files.length, 1);
  const body = JSON.parse(readFileSync(join(r.evidence, r.files[0]), 'utf8'));
  assert.deepEqual([body.run, body.testId, body.retry], ['run-2', 't1', 0]);
  console.log('page froze, file left: ' + r.files[0] + ', run ends ' + /^end (.*)$/m.exec(r.out)[1]);
  r.done();
});

// the red of each of these is a test that timed out; the test is a.spec.js > the test of project desktop
const named = /^EVIDENCE MISSING: desktop > a\.spec\.js > the test \(timed out, retry 0\) left no file in .*evidence$/m;

test('injected: a page that froze and left no file is EVIDENCE MISSING with the test name, and the run fails', async () => {
  // the page froze, and the run ended before the watch's 5 s answer window: the preload wrote nothing
  const r = await play({ FREEZE: '1', FREEZE_WAIT_MS: '1500' });
  assert.equal(r.code, 0);
  assert.match(r.err, named);
  assert.match(r.out, /^end \{"status":"failed"\}$/m);
  assert.deepEqual(r.files, []);
  console.log('page froze, no file: ' + named.exec(r.err)[0].replace(/ in .*$/, '') + ', run ends ' + /^end (.*)$/m.exec(r.out)[1]);
  r.done();
});

test('injected: a timed-out test with no page at all is EVIDENCE MISSING', async () => {
  const r = await play({});
  assert.match(r.err, named);
  assert.match(r.out, /^end \{"status":"failed"\}$/m);
  r.done();
});

test('a file of an earlier run, or of another test, is not the evidence of this one', async () => {
  const old = JSON.stringify({ run: 'run-1', testId: 't1', retry: 0 });
  const other = JSON.stringify({ run: 'run-2', testId: 't2', retry: 0 });
  const retried = JSON.stringify({ run: 'run-2', testId: 't1', retry: 1 });
  const r = await play({}, { files: { 'old.json': old, 'other.json': other, 'retried.json': retried, 'not-json.json': 'x', 'note.txt': 'y' } });
  assert.match(r.err, named);
  assert.match(r.out, /^end \{"status":"failed"\}$/m);
  r.done();
});

test('a test that failed without timing out (its page answered) needs no hang evidence', async () => {
  const r = await play({ STATUS: 'failed' });
  assert.doesNotMatch(r.err, /EVIDENCE MISSING/);
  assert.match(r.out, /^end null$/m);
  r.done();
});
