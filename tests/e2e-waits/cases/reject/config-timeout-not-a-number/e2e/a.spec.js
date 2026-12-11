import { test, expect } from '@playwright/test';
test('a step held open by a gate', async ({ page }) => {
  await expect(page.locator('#ready')).toBeVisible();
});
