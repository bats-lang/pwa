import { test } from '@playwright/test';
export const lasting = (ms) => new Promise((resolve) => { setTimeout(() => { resolve(); }, ms); });
test('x', async () => {
  await lasting(100);
  await new Promise(resolve => setTimeout(() => resolve(), 1000));
});
