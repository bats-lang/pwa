import { test } from '@playwright/test';
test('x', async () => {
  await new Promise(resolve => setTimeout(() => resolve(), 1000));
});
