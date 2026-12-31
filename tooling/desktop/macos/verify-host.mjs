// Verify content against GitHub's Git tree, independent of the app's displayed version.
import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { readFileSync, readdirSync } from 'node:fs';
import { join } from 'node:path';
import assert from 'node:assert/strict';

const commit = 'b7cd893d5f6a7cb54615a62cdda26a78f32f8671';
const url = 'https://api.github.com/repos/ccch1mneyyy/dsh-Go/git/trees/';
const tree = JSON.parse(execFileSync('curl', ['-fsSL', '--retry', '2', url + commit + '?recursive=1'],
  {maxBuffer: 16 * 1024 * 1024}));
assert.equal(tree.sha, commit);
assert.equal(tree.truncated, false);
const prefix = 'runtime/agent-host/';
const files = tree.tree.filter(f => f.type === 'blob' && f.path.startsWith(prefix));
assert.equal(files.length, 60);
console.log('Upstream', commit);
for (const dir of ['runtime/agent-host', ...process.argv.slice(2)]) {
  const entries = readdirSync(dir, { recursive: true, withFileTypes: true });
  assert.equal(entries.filter(e => !e.isDirectory()).length, files.length);
  for (const file of files) {
    const path = join(dir, file.path.slice(prefix.length));
    const bytes = readFileSync(path);
    const hash = createHash('sha1').update('blob ' + bytes.length + '\0').update(bytes).digest('hex');
    assert.equal(hash, file.sha, path);
  }
  console.log(dir, files.length, 'Git blob hashes match');
}
