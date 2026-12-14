import { test, expect } from './site.js';

test.beforeEach(async ({ page }) => {
  await page.goto('./');
  await page.locator('.pad').scrollIntoViewIfNeeded();
});

const slider = (page, name) => page.locator(`[data-gesture="${name}"]`);
const preview = (page, name) => page.locator(`[data-preview="${name}"]`);

// Use rendered rails so these exercise hit targets and pointer capture,
// including the stage's perspective transform.
async function railPoint(edge, fraction) {
  const box = await edge.locator('.rail').boundingBox();
  const vertical = box.height > box.width;
  return [
    box.x + box.width * (vertical ? 0.5 : fraction),
    box.y + box.height * (vertical ? 1 - fraction : 0.5),
  ];
}

test('drags control the correct edge and clamp outside the trackpad', async ({ page }) => {
  for (const name of ['volume', 'brightness', 'keyboard']) {
    const edge = slider(page, name);
    await page.mouse.move(...await railPoint(edge, 0.5));
    await page.mouse.down();
    await expect(edge).toHaveAttribute('aria-valuenow', /^(49|50|51)$/);
    await expect(preview(page, name)).toHaveAttribute('aria-pressed', 'true');
    for (const [fraction, expected] of [[1.2, '100'], [-0.2, '0']]) {
      await page.mouse.move(...await railPoint(edge, fraction), { steps: 4 });
      await expect(edge).toHaveAttribute('aria-valuenow', expected);
      await expect(edge).toHaveAttribute('aria-valuetext', expected + '%');
    }
    await page.mouse.up();
    await expect(page.getByRole('status')).toHaveText('0%');
  }
});

test('keyboard supports bounds, five-point steps and fine adjustment', async ({ page }) => {
  const edge = slider(page, 'brightness');
  await edge.press('End');
  await expect(edge).toHaveAttribute('aria-valuenow', '100');
  await edge.press('ArrowDown');
  await expect(edge).toHaveAttribute('aria-valuenow', '95');
  await preview(page, 'brightness').press('Shift+Alt+ArrowUp');
  await expect(edge).toHaveAttribute('aria-valuenow', '96');
  await edge.press('Home');
  await edge.press('ArrowLeft');
  await expect(edge).toHaveAttribute('aria-valuenow', '0');
  await expect(page.getByRole('status')).toHaveText('0%');
});

test('previews respect reduced motion and a new gesture takes over immediately', async ({ page }) => {
  const brightness = slider(page, 'brightness');
  await preview(page, 'brightness').click();
  await expect(brightness).toHaveCSS('--pos', '58%');
  expect(await page.locator('.pad').evaluate(pad => pad.getAnimations({ subtree: true }).length)).toBe(0);

  await page.emulateMedia({ reducedMotion: 'no-preference' });
  await preview(page, 'keyboard').click();
  await preview(page, 'music').click();
  await brightness.press('End');
  await expect(brightness).toHaveCSS('--pos', '100%');
  await expect(page.locator('.hud use')).toHaveAttribute('href', 'assets/icons.svg#sun-fill');
  await expect(page.locator('.readout')).toBeEmpty();
  await expect(page.locator('.segments')).toBeVisible();
});

test('a swipe skips one track, taps choose direction, and the playlist wraps', async ({ page }) => {
  const music = slider(page, 'music');
  await music.press('End');
  await page.mouse.move(...await railPoint(music, 0.2));
  await page.mouse.down();
  await page.mouse.move(...await railPoint(music, 0.8), { steps: 10 });
  await expect(music).toHaveAttribute('aria-valuenow', '12');
  await page.mouse.up();
  await expect(music).toHaveAttribute('aria-valuetext', 'Track 1');
  await page.mouse.click(...await railPoint(music, 0.2));
  await expect(music).toHaveAttribute('aria-valuetext', 'Track 12');
  await page.mouse.click(...await railPoint(music, 0.8));
  await expect(music).toHaveAttribute('aria-valuetext', 'Track 1');
  await expect(page.getByRole('status')).toContainText('Track 1.');
});

for (const interruption of ['pointercancel', 'lostpointercapture', 'blur', 'pagehide', 'second touch']) {
  test(`${interruption} cancels the swipe and frees the demo for the next input`, async ({ page }) => {
    const music = slider(page, 'music');
    await music.evaluate(edge => {
      edge.addEventListener('pointerdown', event => { edge.dataset.id = event.pointerId; }, { once: true });
    });
    await page.mouse.move(...await railPoint(music, 0.2));
    await page.mouse.down();
    await page.mouse.move(...await railPoint(music, 0.8));
    await expect(page.locator('.readout')).toHaveText('Swipe');
    await music.evaluate((edge, type) => {
      const pointerId = Number(edge.dataset.id);
      if (type === 'pointercancel') edge.dispatchEvent(new PointerEvent(type, { pointerId }));
      else if (type === 'lostpointercapture') edge.releasePointerCapture(pointerId);
      else if (type === 'second touch') {
        edge.dispatchEvent(new PointerEvent('pointerdown', {
          bubbles: true, pointerId: pointerId + 1, pointerType: 'touch', isPrimary: false,
        }));
      }
      else window.dispatchEvent(new Event(type));
    }, interruption);
    await page.mouse.move(10, 10);
    await page.mouse.up();
    await expect(music).toHaveAttribute('aria-valuenow', '3');
    await expect(page.locator('.readout')).toHaveText('Track 3');
    await preview(page, 'music').click();
    await expect(music).toHaveAttribute('aria-valuenow', '4');
  });
}

test.describe('touch', () => {
  test.use({ hasTouch: true, viewport: { width: 375, height: 812 } });

  test('all previews respond to taps and both corners share mute state', async ({ page }) => {
    for (const name of ['brightness', 'keyboard', 'volume', 'music', 'corners']) {
      await preview(page, name).tap();
      await expect(preview(page, name)).toHaveAttribute('aria-pressed', 'true');
      await expect(page.locator('.switcher [aria-pressed=true]')).toHaveCount(1);
      await expect(page.locator('.pad')).toHaveAttribute('data-active', name);
      await expect.poll(() => page.locator('.hud use').evaluate(icon => icon.getBBox().width)).toBeGreaterThan(0);
    }
    await expect(page.locator('.corner[aria-pressed=true]')).toHaveCount(2);
    await page.locator('.corner.left').tap();
    await expect(page.locator('.readout')).toHaveText('Unmuted');
    await page.locator('.corner.right').tap();
    await expect(page.locator('.readout')).toHaveText('Muted');
    await slider(page, 'volume').tap();
    await expect(page.locator('.corner[aria-pressed=true]')).toHaveCount(0);
  });
});
