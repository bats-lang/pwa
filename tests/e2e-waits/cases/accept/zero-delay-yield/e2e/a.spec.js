import { test } from '@playwright/test';
test('a yield to the event loop', async () => {
  await new Promise(r => setTimeout(r, 0));
});
