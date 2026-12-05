import { test, expect } from '@playwright/test';
test('no test.setTimeout above: the budget is the config\'s, not read', async ({ page }) => {
  await expect.poll(() => page.title(), { timeout: 240000 }).toBe('x');
});
