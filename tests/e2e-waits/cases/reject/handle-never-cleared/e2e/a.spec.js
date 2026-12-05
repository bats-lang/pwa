import { test } from '@playwright/test';
test('x', async () => {
  let limit;
  await new Promise(r => { limit = setTimeout(r, 5000); });
});
