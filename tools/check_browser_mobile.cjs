const { chromium, devices } = require('playwright');
const http = require('http');
const fs = require('fs');
const path = require('path');
const assert = require('node:assert/strict');
const base = path.resolve(__dirname, '../build/web');
const server = http.createServer((req, res) => {
  let file = path.join(base, new URL(req.url, 'http://localhost').pathname);
  if (file.endsWith('/')) file += 'index.html';
  try {
    res.setHeader('Content-Type', file.endsWith('.js') ? 'text/javascript' : file.endsWith('.wasm') ? 'application/wasm' : file.endsWith('.html') ? 'text/html' : 'application/octet-stream');
    res.end(fs.readFileSync(file));
  } catch { res.writeHead(404); res.end(); }
});
(async () => {
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  const browser = await chromium.launch({ ...(process.env.CHROME_BIN ? { executablePath: process.env.CHROME_BIN } : {}), headless: true, args: ['--no-sandbox', '--enable-unsafe-swiftshader'] });
  try {
    const context = await browser.newContext({ ...devices['Pixel 7'], viewport: { width: 390, height: 844 }, deviceScaleFactor: 2 });
    const page = await context.newPage();
    const errors = [];
    page.on('pageerror', error => errors.push(error.message));
    await page.goto('http://127.0.0.1:' + server.address().port + '/', { timeout: 120000 });
    await page.waitForFunction(() => window.NottCityTouch?.lastUI?.viewport?.[0] === 390 && window.NottCityTouch.lastUI.scrapland === true, null, { timeout: 120000 });
    const ui = () => page.evaluate(() => window.NottCityTouch.lastUI);
    const cdp = await context.newCDPSession(page);
    const touch = (type, points) => cdp.send('Input.dispatchTouchEvent', { type, touchPoints: points });
    async function layout(width, height) {
      const centre = await page.evaluate(() => document.elementFromPoint(innerWidth / 2, innerHeight / 2)?.tagName);
      assert.equal(centre, 'CANVAS');
      for (const selector of ['.touch-stick', '.touch-actions button:not([hidden])', '.touch-top button:not([hidden])']) {
        const boxes = await page.locator(selector).evaluateAll(nodes => nodes.map(node => {
          const r = node.getBoundingClientRect();
          return { x: r.x, y: r.y, width: r.width, height: r.height };
        }));
        for (const b of boxes) {
          assert(b.x >= 0 && b.y >= 0 && b.x + b.width <= width + 1 && b.y + b.height <= height + 1);
          assert(b.width >= 44 && b.height >= 44);
        }
      }
    }
    await layout(390, 844);
    assert.equal(await page.locator('.touch-top button[aria-label="Open city phone"]').isVisible(), false);
    assert.equal(await page.locator('.touch-top button[aria-label="Choose character"]').isVisible(), false);
    assert.equal(await page.locator('.touch-top button[aria-label="Open city map"]').isVisible(), true);
    const stick = await page.locator('.touch-stick').boundingBox();
    const run = await page.locator('.touch-actions [data-control="CROSS"]').boundingBox();
    const finger = { id: 1, x: stick.x + stick.width / 2, y: stick.y + stick.height / 2 };
    const sprint = { id: 2, x: run.x + run.width / 2, y: run.y + run.height / 2 };
    const before = (await ui()).position;
    await touch('touchStart', [finger]);
    await touch('touchStart', [finger, sprint]);
    finger.y -= stick.width * 0.28;
    await touch('touchMove', [finger, sprint]);
    await page.waitForFunction(start => Math.hypot(...window.NottCityTouch.lastUI.position.map((v, i) => v - start[i])) > 0.6, before, { timeout: 15000 });
    await touch('touchEnd', []);
    assert.equal(await page.locator('.touch-knob').evaluate(node => node.style.transform), 'translate(0px, 0px)');
    assert.equal(await page.locator('#city-touch .held').count(), 0);
    const stopped = (await ui()).position;
    await page.waitForTimeout(500);
    assert(Math.hypot(...(await ui()).position.map((v, i) => v - stopped[i])) < 0.5);
    const yaw = (await ui()).yaw;
    await touch('touchStart', [{ id: 3, x: 260, y: 420 }]);
    await touch('touchMove', [{ id: 3, x: 220, y: 425 }]);
    await touch('touchEnd', []);
    await page.waitForFunction(start => Math.abs(window.NottCityTouch.lastUI.yaw - start) > 0.03, yaw, { timeout: 10000 });
    await page.locator('.touch-top button[aria-label="Open city map"]').tap();
    await page.waitForFunction(() => window.NottCityTouch.lastUI.context === 'map');
    assert.equal(await page.locator('.touch-back').isVisible(), true);
    await page.locator('.touch-back').tap();
    await page.waitForFunction(() => window.NottCityTouch.lastUI.context === 'play');
    await page.setViewportSize({ width: 844, height: 390 });
    await page.waitForFunction(() => window.NottCityTouch.lastUI.viewport[0] === 844);
    await layout(844, 390);
    await page.setViewportSize({ width: 360, height: 740 });
    await page.waitForFunction(() => window.NottCityTouch.lastUI.viewport[0] === 360);
    await layout(360, 740);
    assert.deepEqual(errors, []);
    await context.close();
    const desktop = await browser.newContext({ viewport: { width: 390, height: 740 } });
    const desktopPage = await desktop.newPage();
    await desktopPage.goto('http://127.0.0.1:' + server.address().port + '/', { timeout: 120000 });
    await desktopPage.getByRole('button', { name: 'Phone controller', exact: true }).waitFor({ timeout: 120000 });
    assert.equal(await desktopPage.locator('#city-touch').count(), 0);
    await desktop.close();
    console.log('SCRAPLAND_MOBILE_OK');
  } finally {
    await browser.close();
    server.close();
  }
})().catch(error => {
  console.error(error);
  server.close();
  process.exitCode = 1;
});