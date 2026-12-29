import { test } from '@playwright/test';
test.setTimeout(10000);
test('x', async ({ page }) => {
  await page.waitForTimeout(100);
  await page.waitForTimeout(200);
});
