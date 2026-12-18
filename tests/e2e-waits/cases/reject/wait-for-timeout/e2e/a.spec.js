import { test } from '@playwright/test';
test('x', async ({ page }) => {
  await page.waitForTimeout(500);
});
