#!/bin/bash
set -eu
cd "$(dirname "$0")"
export PATH="/opt/homebrew/bin:/usr/local/bin:$HOME/.local/bin:$PATH"
cli=agent-host/bin/dsh-go-agents.js
case "$1" in
  start) ./node "$cli" start --host 127.0.0.1 --port 0 >/dev/null ;;
  status)
    status=$(./node "$cli" status) || [[ $status == "not running" ]]
    printf '%s\n' "$status" ;;
  stop) ./node "$cli" stop ;;
  *) exit 64 ;;
esac
