import { test, expect } from '@playwright/test';
test('waits for the event', async ({ page }) => {
  test.setTimeout(60000);
  await expect.poll(() => page.title(), { timeout: 60000 }).toBe('x');
});
