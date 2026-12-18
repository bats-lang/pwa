import { test, expect } from '@playwright/test';
test('a jump held until the test releases it', async ({ page }) => {
  let release;
  const gate = new Promise(r => { release = r; });
  await page.route('**/chapter', async route => { await gate; await route.continue(); });
  release();
});
