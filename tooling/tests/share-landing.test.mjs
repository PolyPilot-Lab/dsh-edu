import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { createHash, webcrypto } from 'node:crypto';
import { cpSync, mkdirSync, mkdtempSync, readFileSync, rmSync, statSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import { runInNewContext } from 'node:vm';
import { deflateRawSync } from 'node:zlib';

// The full generator also writes replay_viewer.g.dart. Keep that write in a disposable copy.
function build() {
  const root = mkdtempSync(join(tmpdir(), 'edu-share-'));
  try {
    const generator = 'app/tool/make_replay_viewer.py';
    for (const path of [generator, 'site/share', 'app/assets/brand/emblem.svg', 'app/assets/brand/dsh-edu-icon-1024.png']) {
      cpSync(new URL('../../' + path, import.meta.url), join(root, path), { recursive: true });
    }
    mkdirSync(join(root, 'app/lib/share_code'), { recursive: true });
    execFileSync('python3', [generator, '--out', 'out'], { cwd: root });
    for (const asset of ['viewer.css', 'c.html', 'favicon.svg', 'apple-touch-icon.png']) {
      assert.ok(statSync(join(root, 'out', asset)).size > 0, asset);
    }
    const read = file => readFileSync(join(root, 'out', file), 'utf8');
    const html = read('index.html');
    const scripts = [...html.matchAll(/<script src="([^"]+)"/g)].map(match => match[1]);
    assert.deepEqual(scripts, ['viewer.js', 'share.js']);
    return { html, js: scripts.map(read).join('\n') };
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
}

const { html, js } = build();

// Run the shipped scripts in page order, with no network or browser dependencies.
async function visit(hash, gistContent, precedingFiles = {}, readRaw) {
  const created = [], requests = [];
  const main = {};
  const ids = {};
  for (const [tag, id] of html.matchAll(/<\w+[^>]*\sid="([^"]+)"[^>]*>/g)) {
    ids[id] = { hidden: /\shidden\b/.test(tag), href: tag.match(/href="([^"]+)"/)?.[1], appendChild() {} };
  }
  const document = {
    documentElement: {}, body: {}, addEventListener() {},
    getElementById: id => ids[id], querySelector: selector => selector === 'main' ? main : null,
    querySelectorAll: () => [],
    createElement(tag) {
      const node = { tag, appendChild() {}, addEventListener(type, fn) { this[type] = fn; } };
      created.push(node);
      return node;
    },
  };
  await runInNewContext(js, {
    document, navigator: { language: 'en-US' }, location: { hash }, window: { crypto: webcrypto },
    crypto: webcrypto, URLSearchParams, atob, btoa, DecompressionStream, Blob, TextDecoder, AbortSignal,
    async fetch(url, options) {
      requests.push({ url, openHidden: ids.open.hidden });
      if (url !== 'https://api.github.com/gists/' + gistId) return readRaw(url, options);
      return Response.json({ files: { ...precedingFiles, file: { filename: 'sample.dshgo', content: gistContent } } });
    },
  });
  return { ...ids, document, main, created, requests };
}

// Match app/lib/share_code/share_codec.dart on UTF-8 bytes before compression.
function encode(payload) {
  const bytes = Buffer.from(JSON.stringify({ v: 1, ...payload }));
  const sum = createHash('sha256').update(bytes).digest('base64url').slice(0, 8);
  return deflateRawSync(bytes, { level: 9 }).toString('base64url') + '.' + sum;
}

const profile = encode({ kind: 'profile', name: '练习配置', settings: { subagent: { maxDepth: 3 } } });
const plugin = encode({ kind: 'plugin', plugin: { source: 'github', name: 'notes', spec: 'github:sample/notes#v1' } });
const gistId = 'a'.repeat(32);
const gistParams = 'gist=' + gistId + '&c=' + profile.slice(-8);

test('inline app codes display their contents and retain their exact kind and bytes', async () => {
  for (const [kind, code, title] of [['plugin', plugin, 'notes'], ['profile', profile, '练习配置']]) {
    const page = await visit('#p=' + code);
    assert.equal(page.title.textContent, title);
    assert.equal(page.open.hidden, false);
    assert.equal(page.open.href, 'dshgo://share/' + kind + '?p=' + code);
    assert.equal(page.download.href, 'https://github.com/PolyPilot-Lab/dsh-edu/releases/latest');
    assert.deepEqual(page.requests, []);
  }
});

test('a bare landing page opens the local conversation picker', async () => {
  const page = await visit('');
  assert.equal(page.main.hidden, true);
  assert.equal(page['dv-root'].hidden, false);
  assert.equal(page.document.documentElement.lang, 'en');
  assert.match(page.document.title, /DSH-EDU/);
  const input = page.created.find(node => node.type === 'file');
  assert.match(input.accept, /\.dshgo/);
  let picked = false;
  input.click = () => { picked = true; };
  page.created.find(node => node.tag === 'button').click();
  assert.ok(picked);
  assert.deepEqual(page.requests, []);
});

test('empty, ambiguous, damaged and unsupported links offer no app action', async () => {
  const damaged = profile.slice(0, -1) + (profile.endsWith('A') ? 'B' : 'A');
  for (const params of [
    'p=', 'p=' + profile + '&' + gistParams, 'p=' + plugin + '&p=' + profile,
    'p=' + damaged, 'p=' + encode({ kind: 'unknown' }), 'p=' + encode({ v: 999, kind: 'profile' }),
    'p=' + encode({ kind: 'plugin' }),
    'p=' + encode({ kind: 'plugin', plugin: { name: ' ', source: 'official' } }),
    'p=' + encode({ kind: 'plugin', plugin: { name: 'notes', source: 'unknown' } }),
  ]) {
    const page = await visit('#' + params);
    assert.equal(page.open.hidden, true, params);
    assert.doesNotMatch(page.open.href ?? '', /^dshgo:/);
    assert.equal(page['dv-root'].hidden, true);
    assert.deepEqual(page.requests, []);
  }
});

test('a Gist profile accepts a bare code or escaped JSON and forwards only the reference', async () => {
  const envelope = JSON.stringify({ dshgo: 1, kind: 'profile', code: profile }).replace('.', '\\u002e');
  for (const content of [profile, envelope]) {
    const page = await visit('#' + gistParams, content);
    assert.deepEqual(page.requests, [{ url: 'https://api.github.com/gists/' + gistId, openHidden: true }]);
    assert.equal(page.title.textContent, '练习配置');
    assert.equal(page.open.hidden, false);
    assert.equal(page.open.href, 'dshgo://share/profile?' + gistParams);
  }
});

test('a Gist with several files opens only the profile matching the link checksum', async () => {
  const preceding = {
    other: { filename: 'other.dshgo', content: encode({ kind: 'profile', name: 'other' }) },
    broken: { filename: 'broken.dshgo', content: '{"dshgo":1,"code":' },
    note: { filename: 'note.txt', content: profile },
  };
  const page = await visit('#' + gistParams, profile, preceding);
  assert.equal(page.title.textContent, '练习配置');
  assert.equal(page.open.href, 'dshgo://share/profile?' + gistParams);
  assert.equal((await visit('#' + gistParams, plugin, preceding)).open.hidden, true);
});

test('a failed raw request or response body cannot block the next checked Gist profile', async () => {
  const raw = 'https://gist.githubusercontent.com/';
  const preceding = {
    untrusted: { filename: 'untrusted.dshgo', truncated: true, raw_url: 'https://example.org/file', content: profile },
    first: { filename: 'first.dshgo', truncated: true, raw_url: raw + 'first' },
    second: { filename: 'second.dshgo', truncated: true, raw_url: raw + 'second' },
    last: { filename: 'last.dshgo', truncated: true, raw_url: raw + 'last' },
    unused: { filename: 'unused.dshgo', truncated: true, raw_url: raw + 'unused' },
  };
  const rawRequests = [];
  const page = await visit('#' + gistParams, undefined, preceding, async (url, options) => {
    rawRequests.push([url, options.referrerPolicy, options.credentials, options.signal instanceof AbortSignal]);
    if (url === raw + 'first') throw new TypeError('connection failed');
    if (url === raw + 'second') return { ok: true, async text() { throw new Error('interrupted'); } };
    return new Response(profile);
  });
  assert.deepEqual(rawRequests, ['first', 'second', 'last'].map(name => [raw + name, 'no-referrer', 'omit', true]));
  assert.ok(page.requests.every(request => request.openHidden));
  assert.equal(page.title.textContent, '练习配置');
  assert.equal(page.open.href, 'dshgo://share/profile?' + gistParams);
  const failed = await visit('#' + gistParams, undefined, { first: preceding.first }, async () => {
    throw new TypeError('offline');
  });
  assert.equal(failed.open.hidden, true);
  assert.equal(failed.title.textContent, 'Couldn’t read this Gist');
});

test('a damaged copy with the requested suffix does not shadow a later valid profile', async () => {
  const damaged = plugin.split('.')[0] + '.' + profile.slice(-8);
  const preceding = { broken: { filename: 'broken.dshgo', content: damaged } };
  const page = await visit('#' + gistParams, profile, preceding);
  assert.equal(page.title.textContent, '练习配置');
  assert.equal(page.open.href, 'dshgo://share/profile?' + gistParams);
  assert.equal((await visit('#' + gistParams, undefined, preceding)).open.hidden, true);
});

test('a checked Gist for a newer app keeps the update message', async () => {
  const newer = encode({ v: 999, kind: 'profile' });
  const page = await visit('#gist=' + gistId + '&c=' + newer.slice(-8), newer);
  assert.equal(page.open.hidden, true);
  assert.equal(page.title.textContent, 'Update DSH-EDU to open this');
});

test('a Gist with the wrong checksum or kind never offers an app link', async () => {
  for (const sum of [profile.slice(-8), plugin.slice(-8)]) {
    const page = await visit('#gist=' + gistId + '&c=' + sum, plugin);
    assert.equal(page.open.hidden, true);
    assert.doesNotMatch(page.open.href ?? '', /^dshgo:/);
  }
});
