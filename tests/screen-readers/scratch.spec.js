import { mkdirSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { expect } from '@playwright/test';
import { nvdaTest, voiceOverTest } from '@guidepup/playwright';

const title = 'the scratch page is read as its heading, paragraph and button';

// The spoken phrases are the run's artifact (workflow input log-directory)
async function readScratchPage(page, reader, readerName) {
  await page.goto('/', { waitUntil: 'load' });
  await reader.navigateToWebContent();
  for (let i = 0; i < 20; i++) {
    await reader.next();
  }
  const spoken = (await reader.spokenPhraseLog()).join('\n');
  const directory = process.env.SCREEN_READER_LOG_DIR;
  mkdirSync(directory, { recursive: true });
  writeFileSync(join(directory, `${readerName}.txt`), spoken);
  expect(spoken).toContain('Scratch heading');
  expect(spoken).toContain('Scratch paragraph');
  expect(spoken).toContain('Scratch button');
}

// NVDA on Windows, VoiceOver on macOS: the one screen reader each runner has
if (process.platform === 'win32') {
  nvdaTest(title, async ({ page, nvda }) => readScratchPage(page, nvda, 'nvda'));
} else {
  voiceOverTest(title, async ({ page, voiceOver }) => readScratchPage(page, voiceOver, 'voiceOver'));
}
