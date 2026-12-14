import { defineConfig } from '@playwright/test';
import { baseURL } from './publication.js';

export default defineConfig({
  outputDir: '../../dist/website-tests',
  workers: 3,
  reporter: 'list',
  globalSetup: process.env.LIVE === '1' ? './publication.js' : undefined,
  use: {
    baseURL,
    viewport: { width: 1440, height: 960 },
    reducedMotion: 'reduce',
    trace: 'retain-on-failure',
  },
  projects: ['chromium', 'firefox', 'webkit'].map(browserName => ({
    name: browserName, use: { browserName },
  })),
});
