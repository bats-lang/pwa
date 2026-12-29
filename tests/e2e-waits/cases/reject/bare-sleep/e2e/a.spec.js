import { test } from '@playwright/test';
test('x', async () => {
  await new Promise(r => setTimeout(r, 500));
});
