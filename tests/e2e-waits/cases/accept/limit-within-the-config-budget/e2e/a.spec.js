import { test, expect } from '@playwright/test';
test('the config\'s timeout is the budget', async ({ page }) => {
  await expect.poll(() => page.title(), { timeout: 240000 }).toBe('x');
});
