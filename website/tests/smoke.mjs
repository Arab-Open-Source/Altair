import { spawn, spawnSync } from 'node:child_process';
import { createServer } from 'node:net';
import { setTimeout as delay } from 'node:timers/promises';
import { chromium } from 'playwright';

async function freePort() {
  const server = createServer();
  await new Promise((resolve, reject) => {
    server.once('error', reject);
    server.listen(0, '127.0.0.1', resolve);
  });
  const address = server.address();
  const port = typeof address === 'object' && address ? address.port : 4321;
  await new Promise((resolve) => server.close(resolve));
  return port;
}

const port = await freePort();
const origin = `http://127.0.0.1:${port}`;
const base = `${origin}/Altair`;
const server = spawn('./node_modules/.bin/astro', ['preview', '--host', '127.0.0.1', '--port', String(port)], {
  cwd: process.cwd(),
  detached: true,
  stdio: ['ignore', 'pipe', 'pipe'],
});

let serverOutput = '';
server.stdout.on('data', (chunk) => { serverOutput += chunk.toString(); });
server.stderr.on('data', (chunk) => { serverOutput += chunk.toString(); });

async function waitForServer() {
  for (let attempt = 0; attempt < 80; attempt += 1) {
    try {
      const response = await fetch(base);
      if (response.ok) return;
    } catch {}
    await delay(250);
  }
  throw new Error(`Preview server did not start:\n${serverOutput}`);
}

const errors = [];
let browser;

try {
  await waitForServer();
  browser = await chromium.launch({ headless: true });
  const page = await browser.newPage({ viewport: { width: 1280, height: 800 } });
  page.on('pageerror', (error) => errors.push(`pageerror: ${error.message}`));
  page.on('console', (message) => {
    if (message.type() === 'error') errors.push(`console: ${message.text()}`);
  });

  await page.goto(base, { waitUntil: 'networkidle' });
  if (!(await page.title()).includes('Altair')) throw new Error('Homepage title is missing Altair');
  await page.getByRole('heading', { level: 1, name: /full web stack for Crystal/i }).waitFor();
  await page.getByRole('tab', { name: 'Scaffold' }).click();
  await page.locator('#quickstart-scaffold').waitFor({ state: 'visible' });
  if (await page.locator('#quickstart-install').isVisible()) throw new Error('Quick start tabs did not switch');

  await page.locator('[data-theme-toggle]').click();
  if (await page.locator('html').getAttribute('data-theme') !== 'dark') throw new Error('Theme toggle failed');
  await page.locator('[data-theme-toggle]').click();

  await page.locator('.site-header [data-search-open]').click();
  await page.locator('[data-search-input]').fill('routing');
  await page.locator('.search-hit').first().waitFor();
  await page.locator('[data-search-input]').press('Enter');
  await page.waitForURL(/docs\/routing\.html/);

  await page.locator('.docs-sidebar a[aria-current="page"]').waitFor();
  await page.locator('.code-block').first().waitFor();
  if (await page.locator('.docs-toc a').count() === 0) throw new Error('Docs TOC is missing');
  await page.context().grantPermissions(['clipboard-read', 'clipboard-write'], { origin });
  await page.locator('.code-block [data-code-copy]').first().click();
  await page.waitForFunction(() => document.querySelector('.code-block [data-code-copy] span')?.textContent === 'Copied');
  assertNoHorizontalOverflow(page, 'docs desktop');

  const internalLinks = await page.locator('a[href]').evaluateAll((links) => Array.from(new Set(
    links.map((link) => link.href).filter((href) => href.startsWith(window.location.origin)),
  )));
  for (const href of internalLinks) {
    const response = await page.request.get(href);
    if (!response.ok()) throw new Error(`Broken internal link: ${href} (${response.status()})`);
  }

  const mobile = await browser.newPage({ viewport: { width: 375, height: 812 } });
  mobile.on('pageerror', (error) => errors.push(`mobile pageerror: ${error.message}`));
  await mobile.goto(base, { waitUntil: 'networkidle' });
  await mobile.locator('[data-mobile-nav-open]').click();
  await mobile.locator('[data-mobile-nav]').waitFor({ state: 'visible' });
  await mobile.locator('[data-mobile-nav-close]').click();
  assertNoHorizontalOverflow(mobile, 'home mobile');

  const notFound = await browser.newPage();
  const response = await notFound.goto(`${base}/missing.html`, { waitUntil: 'networkidle' });
  if (response?.status() !== 404) throw new Error(`Expected 404, received ${response?.status()}`);
  await notFound.getByRole('heading', { level: 1, name: /outside the map/i }).waitFor();

  const noScriptContext = await browser.newContext({ javaScriptEnabled: false });
  const noScriptPage = await noScriptContext.newPage();
  await noScriptPage.goto(base, { waitUntil: 'domcontentloaded' });
  const visibleSteps = await noScriptPage.locator('.quickstart-panel:visible').count();
  if (visibleSteps !== 3) throw new Error(`Expected all quick start steps without JavaScript, found ${visibleSteps}`);
  await noScriptPage.goto(`${base}/docs/install.html`, { waitUntil: 'domcontentloaded' });
  await noScriptPage.getByRole('heading', { level: 1, name: 'Installation' }).waitFor();
  await noScriptContext.close();

  if (errors.length > 0) throw new Error(errors.join('\n'));
  console.log('Website smoke checks passed: home, quick start, theme, search, docs, mobile navigation and 404.');
} finally {
  await browser?.close();
  spawnSync('./node_modules/.bin/astro', ['preview', 'stop', '--port', String(port)], {
    cwd: process.cwd(),
    stdio: 'ignore',
  });
  try {
    process.kill(-server.pid, 'SIGTERM');
  } catch {}
}

async function assertNoHorizontalOverflow(page, label) {
  const overflow = await page.evaluate(() => document.documentElement.scrollWidth - window.innerWidth);
  if (overflow > 1) throw new Error(`${label} has ${overflow}px horizontal overflow`);
}
