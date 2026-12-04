import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';

const html = readFileSync(new URL('../dist/index.html', import.meta.url), 'utf8');
const basePath = (process.env.ASTRO_BASE_PATH ?? '/').replace(/\/$/, '');
const siteRoot = `${basePath}/`;
const assetRoot = `${basePath}/_astro/`;

test('renders the confirmed lab identity and a meaningful research empty state', () => {
  assert.match(html, /Lab of One/);
  assert.match(html, /Research/);
  assert.match(html, /No research has been published here yet/);
  assert.doesNotMatch(html, /Replace with a research title/);
});

test('uses the configured base path for local routes and public assets', () => {
  assert.ok(html.includes(`href="${siteRoot}"`));
  assert.ok(html.includes(`href="${siteRoot}favicon.svg"`));
  assert.ok(html.includes(`href="${assetRoot}`));
});

test('renders the centered hero orb inside the decorative art', () => {
  assert.match(html, /<div class="hero-art" aria-hidden="true">[\s\S]*<div class="hero-orb"><\/div>/);
});
