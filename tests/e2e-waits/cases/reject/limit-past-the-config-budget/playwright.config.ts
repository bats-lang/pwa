import { defineConfig } from '@playwright/test';

// timeout: 900000 in a comment is not the config's
const note = 'timeout: 900000 in a string is not the config\'s either';

export default defineConfig({
  testDir: './e2e',
  name: 'timeout: 900000 in a string of the config object',
  webServer: { command: 'npx serve dist', timeout: 600000 },
  /* timeout: 900000 */
  timeout: 60000,
  expect: { timeout: 900000 },
});
