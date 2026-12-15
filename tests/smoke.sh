#!/usr/bin/env bash
# End-to-end check on a docker host: build, run, MCP initialize + tools/list,
# noVNC, persistence across restart. Usage: tests/smoke.sh [image-tag]
set -euo pipefail

IMAGE="${1:-vibepod/browser:smoke}"
NAME="vibepod-browser-smoke-$$"
VOLUME="vibepod-browser-smoke-$$"
cd "$(dirname "$0")/.."

cleanup() {
    docker rm -f "$NAME" >/dev/null 2>&1 || true
    docker volume rm "$VOLUME" >/dev/null 2>&1 || true
}
trap cleanup EXIT

fail() { echo "FAIL: $*" >&2; docker logs "$NAME" 2>&1 | tail -50 >&2 || true; exit 1; }

wait_healthy() {
    local i state
    for i in $(seq 1 90); do
        state="$(docker inspect -f '{{.State.Health.Status}}' "$NAME")"
        [ "$state" = healthy ] && { echo "healthy after $((i * 2))s"; return 0; }
        [ "$(docker inspect -f '{{.State.Running}}' "$NAME")" = true ] || fail "container stopped"
        sleep 2
    done
    fail "not healthy after 180s"
}

mcp() {  # mcp <session-id|-> <json>  -> prints response body (SSE data stripped)
    local headers=(-H 'Content-Type: application/json' -H 'Accept: application/json, text/event-stream')
    [ "$1" != - ] && headers+=(-H "Mcp-Session-Id: $1")
    # Send the Host header a client on vibepod-network sends; BrowserOS rejects
    # non-localhost hosts unless the relay rewrites it.
    headers+=(-H 'Host: vibepod-browser:9201')
    docker exec "$NAME" curl -fsS -D /tmp/h -X POST "${headers[@]}" --data "$2" \
        http://127.0.0.1:9201/mcp | sed -n -e 's/^data: //p' -e t -e '/^{/p'
}

echo "== build"
docker build -t "$IMAGE" .

echo "== run"
docker run -d --name "$NAME" --shm-size=1g -v "$VOLUME:/data" \
    -e USER_UID="$(id -u)" -e USER_GID="$(id -g)" ${BROWSER_NO_SANDBOX:+-e BROWSER_NO_SANDBOX="$BROWSER_NO_SANDBOX"} \
    "$IMAGE" >/dev/null
wait_healthy

echo "== MCP initialize"
init='{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"smoke","version":"1"}}}'
mcp - "$init" | jq -e '.result.serverInfo' || fail "initialize"
session="$(docker exec "$NAME" sh -c "grep -i '^mcp-session-id:' /tmp/h | cut -d' ' -f2 | tr -d '\r'")"
echo "session: ${session:-<none>}"
sid="${session:--}"

echo "== MCP tools/list"
mcp "$sid" '{"jsonrpc":"2.0","method":"notifications/initialized"}' >/dev/null || true
count="$(mcp "$sid" '{"jsonrpc":"2.0","id":2,"method":"tools/list"}' | jq '.result.tools | length')"
[ "${count:-0}" -gt 0 ] || fail "tools/list returned no tools"
echo "tools: $count"

echo "== noVNC"
docker exec "$NAME" curl -fsS -o /dev/null http://127.0.0.1:6080/vnc.html || fail "noVNC"

echo "== persistence"
docker exec "$NAME" test -f /data/profile/Default/Preferences || fail "profile not seeded"
docker restart "$NAME" >/dev/null
wait_healthy
docker exec "$NAME" test -d /data/browserclaw || fail "BROWSERCLAW_DIR missing"

echo "== sidecar analytics flag (manual look)"
docker exec "$NAME" sh -c 'cat /data/browserclaw/claw-server.log 2>/dev/null | grep -i -m5 analytics' || true

echo "PASS"
