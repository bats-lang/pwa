import { defineConfig } from '@playwright/test';
import { screenReaderConfig } from '@guidepup/playwright';

// The scratch page of .github/workflows/screen-readers.yml (pwa#229): the workflow's
// serve-command is read here as the web server's command (area: screen-readers)
export default defineConfig({
  ...screenReaderConfig,
  testDir: '.',
  testMatch: 'scratch.spec.js',
  timeout: 120000,
  reporter: [['list'], ['github']],
  use: { baseURL: 'http://localhost:3738' },
  webServer: {
    command: process.env.SCREEN_READER_SERVE_COMMAND,
    port: 3738,
    reuseExistingServer: false,
  },
});
