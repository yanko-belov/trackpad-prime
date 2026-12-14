import AxeBuilder from '@axe-core/playwright';
import { download } from './publication.js';
import { test, expect } from './site.js';

const phone = { width: 375, height: 812 };

test('download buttons, metadata and local links point to the right destinations', async ({ page, baseURL }) => {
  await page.goto('./');
  const buttons = page.getByRole('link', { name: 'Download for Mac' });
  await expect(buttons).toHaveCount(2);
  for (const link of await buttons.all()) await expect(link).toHaveAttribute('href', download);
  const metadata = JSON.parse(await page.locator('script[type="application/ld+json"]').textContent());
  expect(metadata).toMatchObject({ name: 'Trackpad Prime', url: baseURL, downloadUrl: download });
  await expect(page.locator('link[rel=canonical]')).toHaveAttribute('href', baseURL);
  const broken = await page.locator('a[href^="#"]').evaluateAll(links =>
    links.filter(link => !document.getElementById(link.hash.slice(1))).map(link => link.hash));
  expect(broken).toEqual([]);
  await page.getByRole('link', { name: 'Install guide' }).click();
  await expect(page.locator('#install-title')).toBeInViewport();
  await expect(page.locator('#install')).toContainText('Apple silicon');
});

test('the mobile menu supports keyboard dismissal and closes when focus leaves', async ({ page }) => {
  await page.setViewportSize(phone);
  await page.goto('./');
  const menu = page.getByRole('button', { name: 'Navigation' });
  const links = page.locator('nav a');
  await menu.press('Enter');
  await expect(links.first()).toBeFocused();
  await page.keyboard.press('Escape');
  await expect(menu).toBeFocused();
  await expect(page.locator('nav')).toBeHidden();
  await menu.click();
  await links.last().press('Tab');
  await expect(menu).toHaveAttribute('aria-expanded', 'false');
  await menu.click();
  await page.getByRole('link', { name: 'FAQ' }).click();
  await expect(page.locator('#faq-title')).toBeInViewport();
  await expect(page.locator('nav')).toBeHidden();
});

test('changing breakpoints resets the mobile menu', async ({ page }) => {
  await page.setViewportSize(phone);
  await page.goto('./');
  const menu = page.locator('.menu');
  await menu.click();
  await page.setViewportSize({ width: 1152, height: 800 });
  await expect(menu).toBeHidden();
  await expect(menu).toHaveAttribute('aria-expanded', 'false');
  await page.setViewportSize(phone);
  await expect(page.locator('nav')).toBeHidden();
});

test('every tour panel loads, dialog navigation wraps and Escape restores focus', async ({ page }) => {
  await page.goto('./');
  const panels = ['Controls', 'Gestures', 'Status', 'General'];
  const screen = page.locator('.screen:visible');
  for (const [index, title] of panels.entries()) {
    if (index) await page.locator('.views summary').nth(index).click();
    await expect(page.locator('.views details[open]')).toHaveCount(1);
    await expect(screen).toHaveAttribute('alt', new RegExp('^' + title));
    await screen.scrollIntoViewIfNeeded();
    await screen.evaluate(image => image.decode());
  }
  const expand = page.getByRole('button', { name: 'Enlarge app preview' });
  await expand.press('Enter');
  const dialog = page.getByRole('dialog');
  await expect(dialog).toBeVisible();
  await expect(dialog.locator('strong')).toHaveText('General');
  await page.keyboard.press('ArrowRight');
  await expect(dialog.locator('strong')).toHaveText('Controls');
  await dialog.getByRole('button', { name: 'Previous preview' }).click();
  await expect(dialog.locator('img')).toHaveJSProperty('src', await screen.evaluate(image => image.src));
  await dialog.locator('img').evaluate(image => image.decode());
  await page.keyboard.press('Escape');
  await expect(dialog).toBeHidden();
  await expect(expand).toBeFocused();
});

test('README and tour images keep Retina detail and tint only the selected tab', async ({ page }) => {
  await page.goto('./');
  const screenshots = await page.evaluate(async () => {
    const sources = ['images/controls-light.png', 'images/gestures-dark.png',
      ...Array.from(document.querySelectorAll('.screen'), image => image.src)];
    return Promise.all(sources.map(async src => {
      const image = new Image();
      image.src = src;
      await image.decode();
      const { naturalWidth: width, naturalHeight: height } = image;
      const canvas = document.createElement('canvas');
      canvas.width = width;
      canvas.height = height;
      const ctx = canvas.getContext('2d');
      ctx.drawImage(image, 0, 0);
      // Sample across the whole navigation row, including the gaps. A blue
      // fringe on a neighboring tab would widen the span of tinted pixels.
      const scale = width / 420;
      const pixels = ctx.getImageData(0, Math.round(112 * scale), width, 1).data;
      const tint = [];
      for (let x = 0; x < width; ++x) {
        if (pixels[4 * x + 2] - pixels[4 * x] > 45) tint.push(x / scale);
      }
      return { src, width, height, start: tint[0], end: tint.at(-1) };
    }));
  });
  const selectedTabs = [0, 1, 0, 1, 3, 2]; // README, then tour order
  expect(screenshots).toHaveLength(selectedTabs.length);
  for (const [i, shot] of screenshots.entries()) {
    expect(shot.width, shot.src).toBeGreaterThanOrEqual(840);
    expect(shot.height, shot.src).toBe(shot.width * 730 / 420);
    // PanelTabStyle has a 23 pt inset, five equal segments and 2 pt gaps.
    const left = 23 + selectedTabs[i] * 75.2;
    expect(Math.abs(shot.start - left), shot.src).toBeLessThan(1.5);
    expect(Math.abs(shot.end - (left + 73.2)), shot.src).toBeLessThan(1.5);
  }
});

test('theme persists on reload and still switches when storage is denied', async ({ page }) => {
  await page.goto('./');
  await page.getByRole('button', { name: 'Switch to light mode' }).click();
  await page.reload();
  await expect(page.locator('html')).toHaveAttribute('data-theme', 'light');
  await page.addInitScript(() => {
    Object.defineProperty(window, 'localStorage', { get() { throw new DOMException('Denied', 'SecurityError'); } });
  });
  await page.reload();
  await page.getByRole('button', { name: 'Switch to light mode' }).click();
  await expect(page.locator('html')).toHaveAttribute('data-theme', 'light');
});

test.describe('without JavaScript', () => {
  test.use({ javaScriptEnabled: false, viewport: phone });
  test('download, install and disclosures work without inactive controls', async ({ page }) => {
    await page.goto('./');
    await expect(page.getByRole('link', { name: 'Download for Mac' })).toHaveCount(2);
    await expect(page.getByText('Slide the right edge', { exact: false })).toBeVisible();
    await page.getByRole('link', { name: 'Install guide' }).click();
    await expect(page.locator('#install-title')).toBeInViewport();
    await page.locator('.faq summary').first().click();
    await expect(page.locator('.faq details[open] p')).toBeVisible();
    await expect(page.getByRole('slider')).toHaveCount(0);
    await expect(page.getByRole('button')).toHaveCount(0);
  });
});

for (const size of [100, 200]) {
  test(`reflows without clipped controls at ${size}% font size`, async ({ page }) => {
    await page.goto('./');
    await page.addStyleTag({ content: `html { font-size: ${size}% }` });
    await page.locator('.faq details').evaluateAll(items => items.forEach(item => { item.open = true; }));
    for (const width of [320, 375, 570, 571, 767, 768, 1024, 1440]) {
      await page.setViewportSize({ width, height: 800 });
      const overflow = await page.evaluate(async () => {
        await document.fonts.ready;
        const problems = [];
        const width = document.documentElement.clientWidth;
        if (document.documentElement.scrollWidth > width) problems.push('page');
        for (const el of document.querySelectorAll('a, button, summary, h1, h2, .switcher, footer')) {
          const box = el.getBoundingClientRect();
          if (!box.width || el.matches('.skip')) continue;
          // Measure the label itself. An expanded FAQ rotates a decorative
          // plus sign, which increases scrollWidth even when its text fits.
          const clipped = [...el.childNodes].some(node => {
            if (node.nodeType !== Node.TEXT_NODE || !node.textContent.trim()) return false;
            const range = document.createRange();
            range.selectNodeContents(node);
            const label = range.getBoundingClientRect();
            return label.width > 0 && (label.left < box.left - 1 || label.right > box.right + 1);
          });
          if (box.left < -1 || box.right > width + 1 || clipped) {
            problems.push(el.className || el.textContent.trim());
          }
        }
        return problems;
      });
      expect.soft(overflow, `${width}px`).toEqual([]);
    }
  });
}

test('accessible colors and controls in both themes and the open gallery', async ({ page }) => {
  await page.goto('./');
  async function check() {
    const { violations } = await new AxeBuilder({ page })
      .withTags(['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa', 'wcag22aa']).analyze();
    expect(violations.map(v => [v.id, v.nodes.map(n => [n.target, n.failureSummary])])).toEqual([]);
  }
  await check();
  await page.setViewportSize(phone);
  await page.locator('.theme').click();
  await check();
  await page.locator('.expand').click();
  await check();
});
