import { test, expect } from '@playwright/test';
test('x', async ({ page }) => {
  test.setTimeout(30000);
  await expect.poll(() => page.title(), { timeout: 240000 }).toBe('x');
});
