import { test, expect } from '@playwright/test';
test('no test.setTimeout and no config: the budget is Playwright\'s default, 30000 ms', async ({ page }) => {
  await expect.poll(() => page.title(), { timeout: 240000 }).toBe('x');
});
