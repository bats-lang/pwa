import { test } from '@playwright/test';
export const lasting = (ms) => new Promise((resolve) => { setTimeout(() => { resolve(); }, ms); });
const lasting = (ms) => new Promise((resolve) => { setTimeout(() => { resolve(); }, ms); });
test('x', async () => {
  await lasting(100);
});
