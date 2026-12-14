#!/usr/bin/env bash
# Exit 0 when the MCP endpoint answers an initialize request with HTTP 200.
# The session it opens is deleted again so periodic checks don't pile up.
set -euo pipefail

url="${1:-http://127.0.0.1:${MCP_PORT:-9201}/mcp}"
body='{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"vibepod-browser-healthcheck","version":"1"}}}'
headers="$(mktemp)"
trap 'rm -f "$headers"' EXIT

curl -fsS -o /dev/null -D "$headers" --max-time 5 \
    -X POST \
    -H 'Content-Type: application/json' \
    -H 'Accept: application/json, text/event-stream' \
    --data "$body" \
    "$url"

session="$(tr -d '\r' <"$headers" | awk -F': ' 'tolower($1) == "mcp-session-id" { print $2 }')"
if [ -n "$session" ]; then
    curl -sS -o /dev/null --max-time 5 -X DELETE -H "Mcp-Session-Id: $session" "$url" || true
fi
