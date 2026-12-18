import { test, expect } from '@playwright/test';
test('the config\'s own timeout is the budget, not a nested one', async ({ page }) => {
  await expect.poll(() => page.title(), { timeout: 90000 }).toBe('x');
});
