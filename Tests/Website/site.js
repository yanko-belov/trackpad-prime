import { readdirSync } from 'node:fs';
import { join } from 'node:path';
import { test as base, expect } from '@playwright/test';
import { docs } from './publication.js';

const files = new Set(readdirSync(docs, { recursive: true }));

// Intercept the real Pages URL so local tests catch broken project-relative
// paths. Only the explicit live run needs network access.
export const test = base.extend({
  page: async ({ page, baseURL }, use) => {
    const errors = [];
    page.on('pageerror', error => errors.push(error.message));
    page.on('response', response => {
      if (response.status() >= 400) errors.push(`${response.status()} ${response.url()}`);
    });
    await page.route('**/*', route => {
      const url = new URL(route.request().url());
      url.search = url.hash = '';
      if (!url.href.startsWith(baseURL)) {
        errors.push(`Unexpected request to ${url.href}`);
        return route.abort();
      }
      if (process.env.LIVE === '1') return route.continue();
      const name = url.href.slice(baseURL.length) || 'index.html';
      if (!files.has(name)) return route.fulfill({ status: 404 });
      return route.fulfill({ path: join(docs, name) });
    });
    await use(page);
    expect(errors).toEqual([]);
  },
});

export { expect };
