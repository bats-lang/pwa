import { defineConfig } from '@playwright/test';

// The project the bats test test_wasm_tiers_under_the_watch (tests/static-pages)
// runs under gen-pwa test (bats-lang/pwa#377): the
// example's app, served by gen-pwa test at PWA_TEST_BASE_URL, in a Chromium
// that lets the spec ask V8 which tier each wasm function is in
export default defineConfig({
  testDir: './e2e',
  timeout: 30000,
  reporter: 'list',
  use: {
    baseURL: process.env.PWA_TEST_BASE_URL,
    headless: true,
  },
  projects: [
    {
      name: 'chromium',
      use: {
        browserName: 'chromium',
        launchOptions: { args: ['--no-sandbox', '--js-flags=--allow-natives-syntax'] },
      },
    },
  ],
});
