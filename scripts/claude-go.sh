#!/usr/bin/env bash
# Run Claude Code with OpenCode Go models next to the Claude models.
#
#   claude-go             # /model lists the Claude models and a `go-<id>` row for each Go model
#   claude-go --model go-kimi-k3
#   claude-go -p 'hello'  # all arguments go to claude
#
# Keeps the claude.ai login. The Go key is read from OPENCODE_GO_KEY_FILE
# (default ~/.config/creds/opencode.txt).
set -euo pipefail

export OPENCODE_GO_KEY_FILE="${OPENCODE_GO_KEY_FILE:-$HOME/.config/creds/opencode.txt}"
if [ ! -r "$OPENCODE_GO_KEY_FILE" ]; then
  echo "claude-go: no Go key at $OPENCODE_GO_KEY_FILE" >&2
  exit 1
fi
export OPENCODE_GO_CACHE="${XDG_CACHE_HOME:-$HOME/.cache}/claude-go-models.json"
mkdir -p "$(dirname "$OPENCODE_GO_CACHE")"

# Any API key or token would replace the login and turn off the claude.ai connectors.
unset ANTHROPIC_API_KEY ANTHROPIC_AUTH_TOKEN

exec node "@proxy@" claude "$@"
