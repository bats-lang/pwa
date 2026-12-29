import { test } from '@playwright/test';
test('a limit whose handle is cleared', async ({ page }) => {
  let limit;
  const gave = new Promise(r => { limit = setTimeout(r, 5000); });
  await page.title();
  clearTimeout(limit);
});
