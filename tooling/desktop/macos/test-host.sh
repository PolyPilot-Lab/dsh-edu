#!/bin/bash
# Isolate both the installed copy and all sessions from the account's real host.
set -euo pipefail
cd "$(dirname "$0")/../../.."
export HOME=$(mktemp -d)
export DSH_GO_GATEWAY_HOST=127.0.0.1
unset DSH_GO_HOST_HOME
app="$HOME/DSH Go Host.app"
resources="$app/Contents/Resources"
ctl="$resources/host.sh"
trap '"$ctl" stop >/dev/null 2>&1 || true; rm -rf "$HOME"' EXIT
ditto -xk "dist/DSH Go Host.zip" "$HOME"
codesign --verify --deep --strict "$app"
diff -qr runtime/agent-host "$resources/agent-host"
test "$("$ctl" status)" = 'not running'
"$ctl" start
"$ctl" status | grep '^running: http://127\.0\.0\.1:'
"$resources/node" --input-type=module <<'JS'
import assert from 'node:assert/strict';
import {readFile, stat} from 'node:fs/promises';
const file = process.env.HOME + '/.dsh-go/agents/host.json';
assert.equal((await stat(file)).mode & 0o777, 0o600);
const {url, token} = JSON.parse(await readFile(file, 'utf8'));
const endpoint = new URL('/dsh-go/v1/agent-backends', url);
assert.equal(endpoint.hostname, '127.0.0.1');
assert.equal((await fetch(endpoint)).status, 401);
assert.equal((await fetch(endpoint, {headers: {authorization: 'Bearer ' + token}})).status, 200);
JS
"$ctl" stop
test "$("$ctl" status)" = 'not running'
echo 'Host smoke test passed'
