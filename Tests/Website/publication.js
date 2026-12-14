import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { readFile } from 'node:fs/promises';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';

export const docs = fileURLToPath(new URL('../../docs/', import.meta.url));
export const baseURL = 'https://yanko-belov.github.io/trackpad-prime/';
export const download = 'https://github.com/yanko-belov/trackpad-prime/releases/latest/download/Trackpad-Prime.zip';

async function fetchBytes(url) {
  const response = await fetch(url, { signal: AbortSignal.timeout(30000) });
  assert(response.ok, `${response.status} fetching ${url}`);
  return Buffer.from(await response.arrayBuffer());
}

// Only run once before LIVE=1 browser tests. Don't open or extract the download.
export default async function checkPublication() {
  const files = execFileSync('git', ['ls-files', '-z', '--', '.'], { cwd: docs, encoding: 'utf8' })
    .split('\0').filter(name => name && name !== '.nojekyll');
  assert(files.includes('index.html'), 'No tracked site found in docs/');
  await Promise.all(files.map(async name => {
    const url = new URL(name === 'index.html' ? '' : name, baseURL);
    const [remote, local] = await Promise.all([fetchBytes(url), readFile(join(docs, name))]);
    assert(remote.equals(local), `Published ${url} differs from docs/${name}`);
  }));
  const [zip, checksum] = await Promise.all([fetchBytes(download), fetchBytes(download + '.sha256')]);
  const digest = createHash('sha256').update(zip).digest('hex');
  assert.equal(checksum.toString().trim(), `${digest}  Trackpad-Prime.zip`, 'Release checksum mismatch');
  console.log(`Matched ${files.length} published site files and the release ZIP checksum.`);
}
