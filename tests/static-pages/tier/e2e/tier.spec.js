import { test, expect } from '@playwright/test';
import { writeFileSync } from 'node:fs';

// The page watch and V8's wasm tiers (bats-lang/pwa#377). With the DevTools
// debugger on, V8 compiles every wasm function of the page as Liftoff code
// for debugging and never tiers it up, so a timed test (tagged @serial)
// would measure a tier no user's browser runs. The watch leaves the
// debugger off for such a test's pages; every other test keeps it on from
// the page's creation, so a page that stops answering still gives its
// frames. Each test classifies the exports of the app's instance with V8's
// own natives (--allow-natives-syntax, in this project's config), prints
// them, and writes them to a file in the project's directory, which the bats
// test reads (tests/static-pages, test_wasm_tiers_under_the_watch).
const tiers = async (page) => {
  await page.addInitScript(() => {
    const instantiate = WebAssembly.instantiate;
    WebAssembly.instantiate = async (...args) => {
      const made = await instantiate.apply(WebAssembly, args);
      window.tierInstance = made.instance || made;
      return made;
    };
  });
  await page.goto('/');
  await page.waitForFunction(() => window.tierInstance && document.body.textContent.includes('BATS PWA'), null, { timeout: 15000 });
  return page.evaluate(() => {
    const of = new Function('f', 'return %IsWasmDebugFunction(f) ? "debug" : %IsTurboFanFunction(f) ? "turbofan" : %IsLiftoffFunction(f) ? "liftoff" : "uncompiled"');
    const kinds = { debug: 0, turbofan: 0, liftoff: 0, uncompiled: 0 };
    for (const f of Object.values(window.tierInstance.exports)) if (typeof f === 'function') kinds[of(f)] += 1;
    return kinds;
  });
};

test('a test tagged @serial runs the app\'s wasm in the tiers it has without the watch', { tag: '@serial' }, async ({ page }) => {
  const kinds = await tiers(page);
  console.log('wasm tiers of a test tagged @serial: ' + JSON.stringify(kinds));
  writeFileSync('tiers-serial.json', JSON.stringify(kinds));
  expect(kinds.debug).toBe(0);
  expect(kinds.liftoff + kinds.turbofan).toBeGreaterThan(0);
});

test('an untagged test has the debugger on from the page\'s creation', async ({ page }) => {
  const kinds = await tiers(page);
  console.log('wasm tiers of an untagged test: ' + JSON.stringify(kinds));
  writeFileSync('tiers-untagged.json', JSON.stringify(kinds));
  expect(kinds.debug).toBeGreaterThan(0);
});
