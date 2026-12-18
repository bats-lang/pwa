import { test, expect } from '@playwright/test';
test('a budget written as an expression is not read, so the limit below it is not judged', async ({ page }, testInfo) => {
  test.setTimeout(testInfo.timeout + 300000);
  await expect.poll(() => page.title(), { timeout: 240000 }).toBe('x');
});
