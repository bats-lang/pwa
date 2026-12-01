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
import { createRequire } from 'node:module';
import { openSync, readSync, closeSync, statSync, mkdtempSync, mkdirSync, writeFileSync, readdirSync, readFileSync, rmSync } from 'node:fs';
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
exports.test = { info() { if (process.env.NO_INFO) throw new Error('outside a test'); return { testId: 't1', titlePath: ['a.spec.js', 'the test'], project: { name: 'desktop' }, timeout: Number(process.env.TEST_TIMEOUT) }; } };
`;
// the driver launches, waits for an evidence file (or ends after WAIT_MS), and says what launch returned
const DRIVER = `
if (process.env.NO_CORE_NEEDED) { console.log('ran unchanged'); process.exit(0); }
const { EventEmitter } = require('events');
const fs = require('fs');
const mode = process.env.MODE;
const counts = { sessions: 0, enable: 0 };
const scene = { paused: false, resumes: 0 };
const session = Object.assign(new EventEmitter(), {
  send: async (method) => {
    if (method === 'Debugger.enable') counts.enable += 1;
    if (method === 'Debugger.pause' && (mode === 'frames' || mode === 'native')) setImmediate(() => session.emit('Debugger.paused', { reason: 'other', callFrames: [{ functionName: 'loop', url: 'http://x/a.js', location: { scriptId: '1', lineNumber: 3, columnNumber: 4 } }] }));
    // a page that runs no script while the pause is waited for (3 s) and the profile is taken (2 s), and
    // runs script 4 s after the pause was asked for: the pause fires then, in the profile's window
    if (method === 'Debugger.pause' && mode === 'late-script') setTimeout(() => { scene.paused = true; session.emit('Debugger.paused', { reason: 'other', callFrames: [] }); }, 4000);
    if (method === 'Debugger.resume') { scene.paused = false; scene.resumes += 1; }
    if (method === 'Profiler.stop') return { profile: { nodes: [{ callFrame: { functionName: 'busy', url: 'u', lineNumber: 0, columnNumber: 0 }, hitCount: 9 }, { callFrame: { functionName: 'idle', url: 'u', lineNumber: 1, columnNumber: 0 }, hitCount: 1 }] } };
    return {};
  },
});
const page = Object.assign(new EventEmitter(), {
  isClosed: () => false, url: () => 'http://x/',
  evaluate: () => (process.env.ANSWERS ? Promise.resolve(1) : new Promise(() => {})),
  probe: () => !scene.paused,
  context: () => ({ newCDPSession: async () => { counts.sessions += 1; if (mode === 'no-session') throw new Error('no session for you'); return session; } }),
});
const early = process.env.EARLY === '1';
// pwa#231: a browser whose process list names a renderer (FROZEN_PID, SIGSTOPped by the test, idle) and a GPU process
const browserSession = Object.assign(new EventEmitter(), {
  send: async (method) => (method === 'SystemInfo.getProcessInfo' ? { processInfo: [{ id: Number(process.env.FROZEN_PID), type: 'renderer', cpuTime: 1 }, { id: Number(process.env.GPU_PID), type: 'gpu', cpuTime: 1 }] } : {}),
  detach: async () => {},
});
const browser = Object.assign(new EventEmitter(), {
  newBrowserCDPSession: async () => browserSession,
  browserType: () => (mode === 'bad-browser' ? null : { name: () => 'chromium' }),
  contexts: () => (early ? [] : [{ pages: () => [page] }]),
});
if (early) browser.newContext = async () => Object.assign(new EventEmitter(), { pages: () => [] });
if (mode === 'one-client') {
  // the routes by which the watch reaches a spinning page (ROUTES: both, page, scans); newContext is
  // defined before launch returns, which is when the preload wraps it (a later assignment would replace the wrapper)
  const routes = process.env.ROUTES;
  const scanned = Object.assign(new EventEmitter(), { pages: () => [page] });
  // the context newContext makes keeps no page in pages(), so only its page event can reach the page
  const made = Object.assign(new EventEmitter(), { pages: () => [] });
  browser.contexts = () => (routes === 'page' ? [] : [scanned]);
  if (routes !== 'scans') browser.newContext = async () => made;
}
globalThis.__browser = browser;
(async () => {
  const launched = await require('playwright-core').chromium.launch();
  console.log('launched ' + (launched === browser));
  if (mode === 'one-client') {
    if (process.env.ROUTES !== 'scans') {
      const made = await launched.newContext();
      made.emit('page', page);
      made.emit('page', page);
    }
    await new Promise((r) => setTimeout(r, 3000));
    console.log('counts ' + JSON.stringify(counts));
    process.exit(0);
  }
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
    try {
      found = mode === 'native' ? fs.readdirSync(dir).some((f) => f.endsWith('.json') && fs.readFileSync(dir + '/' + f, 'utf8').includes('native')) : fs.readdirSync(dir).length > 0;
    } catch (e) { /* not made yet */ }
    if (found) break;
    await new Promise((r) => setTimeout(r, 200));
  }
  await new Promise((r) => setTimeout(r, 300));
  if (mode === 'late-script') console.log('answers ' + page.probe() + ' resumes ' + scene.resumes);
  process.exit(0);
})();
`;

function play(env, { withCore = true, withTest = true, requires = 1 } = {}) {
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
    child.stdout.on('data', (d) => { out += d; });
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
  assert.deepEqual(counts, { sessions: 1, enable: 1 });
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

// pwa#231: the native stacks of a frozen renderer. The stand-in browser names a real process, SIGSTOPped, as its renderer and
// the real tools of the machine take its stacks; a part the machine lacks reads `not available: <why>`, and the test says which
const watch = createRequire(import.meta.url)(WATCH);

test('a frozen renderer (SIGSTOP) gets its stacks, its kernel state, cgroup and the kernel log in the capture file', async () => {
  const frozen = spawn(process.execPath, ['-e', 'setInterval(() => {}, 1000)'], { stdio: 'ignore' });
  const gpu = spawn(process.execPath, ['-e', 'setInterval(() => {}, 1000)'], { stdio: 'ignore' });
  try {
    await new Promise((resolve) => setTimeout(resolve, 500));
    frozen.kill('SIGSTOP');
    const r = await play({ MODE: 'native', WAIT_MS: '120000', FROZEN_PID: String(frozen.pid), GPU_PID: String(gpu.pid) });
    const body = r.read(r.files.filter((f) => f.endsWith('.json'))[0]);
    const one = body.native.renderers[0];
    assert.equal(one.pid, frozen.pid);
    assert.equal(one.kernel[0].state, 'T', 'the main thread is stopped');
    assert.ok(one.cgroup.path || /^not available/.test(one.cgroup.cgroup));
    const stacks = one.gdb.ok ? `${one.gdb.mainThread.frames.length} frames of gdb` : `${JSON.stringify(one.gdb).slice(0, 80)}; fallback ${JSON.stringify(one.fallback).slice(0, 160)}`;
    if (one.gdb.ok) assert.ok(one.gdb.mainThread.frames[0].pc);
    else assert.match(JSON.stringify(one.gdb) + JSON.stringify(one.fallback), /not available: /);
    assert.ok(typeof one.gdb.core === 'string' ? /^not available: /.test(one.gdb.core) : (one.gdb.core.bytes > 0));
    assert.equal(body.native.others[0].pid, gpu.pid);
    assert.ok(typeof body.native.kernelLog === 'string' ? /^not available: /.test(body.native.kernelLog) : Array.isArray(body.native.kernelLog.lines));
    console.log(`frozen renderer ${frozen.pid}: main thread state ${one.kernel[0].state}, stacks: ${stacks}`);
    r.done();
  } finally { frozen.kill('SIGKILL'); gpu.kill('SIGKILL'); }
});

test('a busy renderer is not attached to', async () => {
  const frozen = spawn(process.execPath, ['-e', 'setInterval(() => {}, 1000)'], { stdio: 'ignore' });
  try {
    const processes = watch.cpuOver([{ id: frozen.pid, type: 'renderer', cpuTime: 1 }], [{ id: frozen.pid, type: 'renderer', cpuTime: 1.5 }], 1000);
    assert.deepEqual(watch.frozenOf(processes).busy.map((p) => p.pid), [frozen.pid]);
    assert.deepEqual(watch.frozenOf(watch.cpuOver([{ id: 7, type: 'renderer', cpuTime: 1 }], [{ id: 7, type: 'renderer', cpuTime: 1.05 }], 1000)).busy, []);
  } finally { frozen.kill('SIGKILL'); }
});

test('every command has a hard limit: one that never returns is ended, and its group with it', async () => {
  const started = Date.now();
  const never = await watch.run('sh', ['-c', 'sleep 60 & wait'], 400);
  assert.equal(never.ok, false);
  assert.equal(never.timedOut, true);
  assert.ok(Date.now() - started < 5000, `ended after ${Date.now() - started} ms`);
  console.log(`a command that never returns: ended after ${never.ms} ms (limit 400 ms), timedOut ${never.timedOut}`);
  const wrapped = watch.rooted(['gdb', '-p', '1'], 15000);
  assert.deepEqual(wrapped.slice(wrapped.indexOf('timeout')), ['timeout', '-s', 'KILL', '13', 'gdb', '-p', '1']);
});

const MAPS = [
  '55d0c0000000-55d0c0100000 r--p 00000000 08:01 100 /opt/chrome/chrome',
  '55d0c0100000-55d0c0900000 r-xp 00100000 08:01 100 /opt/chrome/chrome',
  '7f1000000000-7f1000200000 r--p 00000000 08:01 200 /lib/x86_64-linux-gnu/libc.so.6',
  '7f1000200000-7f1000300000 r-xp 00200000 08:01 200 /lib/x86_64-linux-gnu/libc.so.6',
  '7f2000000000-7f2000001000 rwxp 00000000 00:00 0',
  '7ffc00000000-7ffc00021000 rw-p 00000000 00:00 0 [stack]',
  '',
].join('\n');

test('the maps: the binary and the libraries by their lowest mapping, anonymous executable memory named', () => {
  const maps = watch.parseMaps(MAPS, '/opt/chrome/chrome');
  assert.equal(maps.exeBase, '55d0c0000000');
  assert.deepEqual(maps.modules.map((m) => m.path), ['/opt/chrome/chrome', '/lib/x86_64-linux-gnu/libc.so.6']);
  assert.equal(maps.regions.length, 6);
  assert.equal(maps.regions[4].file, '(anonymous executable memory)');
  assert.equal(maps.regions[5].file, null);
});

const GDB = [
  'Thread 2 (Thread 0x7f1000a00700 (LWP 4243) "ThreadPool"):',
  '#0  0x00007f1000210001 in epoll_wait () from /lib/x86_64-linux-gnu/libc.so.6',
  '',
  'Thread 1 (Thread 0x7f1000b00700 (LWP 4242) "CrRendererMain"):',
  '#0  0x00007f1000250010 in __futex_abstimed_wait_common () from /lib/x86_64-linux-gnu/libc.so.6',
  '#1  0x000055d0c0200200 in base::WaitableEvent::Wait ()',
  '#2  0x00007f2000000010 in ?? ()',
  '',
].join('\n');

test('the gdb output: each thread by its LWP, the main thread, each frame with its module and offset', () => {
  const maps = watch.parseMaps(MAPS, '/opt/chrome/chrome');
  const parsed = watch.parseGdb(GDB, 4242, maps);
  assert.equal(parsed.threads.length, 2);
  assert.equal(parsed.mainThread.name, 'CrRendererMain');
  assert.equal(parsed.mainThread.number, 1);
  assert.equal(parsed.mainThread.frames.length, 3);
  assert.equal(parsed.mainThread.frames[0].module, '/lib/x86_64-linux-gnu/libc.so.6');
  assert.equal(parsed.mainThread.frames[0].offset, '0x250010');
  assert.equal(parsed.mainThread.frames[1].module, '/opt/chrome/chrome');
  assert.equal(parsed.mainThread.frames[1].offset, '0x200200');
  assert.equal(parsed.mainThread.frames[2].module, '(anonymous executable memory)');
  assert.equal(parsed.mainThread.frames[2].offset, undefined);
  assert.equal(watch.parseGdb('no threads here', 1, maps).mainThread, null);
});

test('the cgroup: the v2 line names the directory, each file is read or says why not', () => {
  const root = mkdtempSync(join(tmpdir(), 'pwa-cgroup-'));
  try {
    mkdirSync(join(root, 'proc', '77'), { recursive: true });
    mkdirSync(join(root, 'sys', 'user.slice', 'app'), { recursive: true });
    writeFileSync(join(root, 'proc', '77', 'cgroup'), '12:cpu:/old\n0::/user.slice/app\n');
    writeFileSync(join(root, 'sys', 'user.slice', 'app', 'memory.events'), 'low 0\nhigh 0\nmax 0\noom 0\noom_kill 2\n');
    writeFileSync(join(root, 'sys', 'user.slice', 'app', 'cgroup.freeze'), '1\n');
    const found = watch.cgroupEvidence(77, { proc: join(root, 'proc'), cgroup: join(root, 'sys') });
    assert.equal(found.path, '/user.slice/app');
    assert.match(found.files['memory.events'], /oom_kill 2/);
    assert.equal(found.files['cgroup.freeze'], '1');
    assert.equal(found.files['memory.max'], 'not available: ENOENT');
    assert.equal(watch.parseCgroup('1:name=systemd:/x\n'), null);
    assert.match(watch.cgroupEvidence(78, { proc: join(root, 'proc'), cgroup: join(root, 'sys') }).cgroup, /^not available: no cgroup v2 line/);
  } finally { rmSync(root, { recursive: true, force: true }); }
});

test('the kernel log: the lines that matter, the last 40, and how many matched', () => {
  const log = ['[1.0] usb 1-1: new device', '[2.0] Out of memory: Killed process 4242 (chrome)', '[3.0] eth0: link up', '[4.0] INFO: task chrome:4242 blocked for more than 120 seconds.'];
  const found = watch.parseKernelLog(log.join('\n'));
  assert.deepEqual(found.lines, [log[1], log[3]]);
  assert.equal(found.matched, 2);
  const many = Array.from({ length: 100 }, (_, i) => `[${i}] segfault at 0 ip 0`).join('\n');
  assert.equal(watch.parseKernelLog(many).lines.length, 40);
  assert.equal(watch.parseKernelLog(many).lines[39], '[99] segfault at 0 ip 0');
  assert.equal(watch.parseKernelLog('').matched, 0);
});

test('a process blocked in a futex (not stopped): its stacks and a core that is an ELF file, or why there is none', async () => {
  const blocked = spawn(process.execPath, ['-e', 'Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0)'], { stdio: 'ignore' });
  const root = mkdtempSync(join(tmpdir(), 'pwa-core-'));
  try {
    await new Promise((resolve) => setTimeout(resolve, 1000));
    const found = await watch.stacksOf(blocked.pid, join(root, 'blocked.core'), true);
    assert.equal(found.pid, blocked.pid);
    if (found.gdb.ok) {
      assert.ok(found.gdb.threadCount >= 1);
      assert.ok(found.gdb.mainThread.frames.length > 0);
      assert.match(found.gdb.mainThread.frames.map((f) => f.text).join(' '), /futex|wait|syscall|ppoll/i);
    } else assert.match(JSON.stringify(found.gdb) + JSON.stringify(found.fallback), /not available: /);
    let core = 'no core asked';
    if (typeof found.gdb.core === 'object') {
      const magic = Buffer.alloc(4); const fd = openSync(found.gdb.core.file, 'r'); readSync(fd, magic, 0, 4, 0); closeSync(fd);
      assert.equal(magic.toString('latin1'), '\x7fELF');
      assert.equal(statSync(found.gdb.core.file).size, found.gdb.core.bytes);
      core = `an ELF core of ${found.gdb.core.bytes} bytes`;
    } else {
      assert.match(String(found.gdb.core), /^not available: /);
      core = found.gdb.core.slice(0, 100);
    }
    console.log(`blocked process ${blocked.pid}: gdb ${found.gdb.ok ? found.gdb.mainThread.frames.length + ' frames' : 'none'}, core: ${core}`);
  } finally { blocked.kill('SIGKILL'); rmSync(root, { recursive: true, force: true }); }
});
