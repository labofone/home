import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { readFileSync } from 'node:fs';
import test from 'node:test';

const releases = new URL('../dist/releases/', import.meta.url);
const latest = () => readFileSync(new URL('latest.txt', releases), 'utf8').trim();

test('publishes the installer and the latest tag pointer', () => {
  assert.match(latest(), /^v\d+\.\d+\.\d+$/);
  const installer = readFileSync(new URL('install.sh', releases), 'utf8');
  assert.match(installer, /https:\/\/labofone\.github\.io\/home\/releases/);
  assert.match(installer, /latest\.txt/);
});

test('publishes the archive, zip, installer, and checksums for the latest tag', () => {
  const tag = latest();
  const tagDir = new URL(`${tag}/`, releases);
  const sums = readFileSync(new URL('SHA256SUMS', tagDir), 'utf8');
  const expected = new Map(
    sums
      .trim()
      .split('\n')
      .map((line) => {
        const [digest, name] = line.split(/\s+/);
        return [name, digest];
      }),
  );
  for (const name of [`harness-${tag}.tar.gz`, `harness-${tag}.zip`, 'install.sh']) {
    const digest = createHash('sha256')
      .update(readFileSync(new URL(name, tagDir)))
      .digest('hex');
    assert.equal(digest, expected.get(name), `${name} matches SHA256SUMS`);
  }
  assert.equal(
    readFileSync(new URL('install.sh', releases), 'utf8'),
    readFileSync(new URL('install.sh', tagDir), 'utf8'),
    'the root and tag installers are the same file',
  );
});

test('renders the releases index with the one-step command', () => {
  const html = readFileSync(new URL('index.html', releases), 'utf8');
  assert.match(
    html,
    /curl -fsSL https:\/\/labofone\.github\.io\/home\/releases\/install\.sh \| bash/,
  );
});
