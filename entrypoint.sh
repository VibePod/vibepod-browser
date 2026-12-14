#!/usr/bin/env bash
# vibepod-browser entrypoint: run BrowserOS neo on Xvfb with noVNC and an MCP relay.
set -euo pipefail

USER_UID="${USER_UID:-1000}"
USER_GID="${USER_GID:-1000}"
DATA_DIR="${DATA_DIR:-/data}"
DISPLAY_NUM="${DISPLAY_NUM:-99}"
SCREEN_SIZE="${SCREEN_SIZE:-1920x1080x24}"
MCP_PORT="${MCP_PORT:-9201}"
NOVNC_PORT="${NOVNC_PORT:-6080}"
# BrowserOS neo's own ports (pinned below to the values it picks by default).
# The proxy port is the MCP entry point named in /data/browserclaw/runtime.json.
BROWSEROS_PROXY_PORT=9010
BROWSEROS_SERVER_PORT=9210
BROWSEROS_CDP_PORT=9110
VNC_PORT=5900
MCP_WAIT_SECONDS="${MCP_WAIT_SECONDS:-90}"

log() { printf '[vibepod-browser] %s\n' "$*" >&2; }
die() { log "error: $*"; exit 1; }

# --- stage 1: root -> runtime user -------------------------------------------
setup_user_and_drop() {
    if [ "$USER_UID" != 0 ]; then
        getent group "$USER_GID" >/dev/null || groupadd --gid "$USER_GID" browser
        if ! getent passwd "$USER_UID" >/dev/null; then
            useradd --uid "$USER_UID" --gid "$USER_GID" --home-dir /home/browser \
                --create-home --shell /bin/bash browser
        fi
    fi
    mkdir -p "$DATA_DIR"
    chown "$USER_UID:$USER_GID" "$DATA_DIR"
    # Stale X locks survive `docker restart`.
    rm -f "/tmp/.X${DISPLAY_NUM}-lock" "/tmp/.X11-unix/X${DISPLAY_NUM}"
    export VIBEPOD_BROWSER_DROPPED=1
    if [ "$USER_UID" = 0 ]; then
        exec "$0" "$@"
    fi
    HOME="$(getent passwd "$USER_UID" | cut -d: -f6)"
    export HOME
    exec gosu "$USER_UID:$USER_GID" "$0" "$@"
}

# --- stage 2: runtime user ---------------------------------------------------
seed_profile() {
    local prefs="$DATA_DIR/profile/Default/Preferences"
    if [ -e "$prefs" ]; then
        return 0
    fi
    log "first start: seeding profile in $DATA_DIR/profile"
    mkdir -p "$(dirname "$prefs")"
    cat >"$prefs" <<'EOF'
{"browser":{"check_default_browser":false,"has_seen_welcome_page":true},"browseros":{"onboarding_completed":true}}
EOF
}

wait_for_x() {
    local i
    for i in $(seq 1 50); do
        [ -S "/tmp/.X11-unix/X${DISPLAY_NUM}" ] && return 0
        sleep 0.2
    done
    die "Xvfb did not create display :${DISPLAY_NUM}"
}

# Chromium's profile lock records the hostname, which changes whenever the
# container is recreated; the browser then refuses to start. One volume serves
# one container, so a lock found at startup is always stale.
clear_profile_lock() {
    rm -f "$DATA_DIR/profile/SingletonLock" "$DATA_DIR/profile/SingletonCookie" \
        "$DATA_DIR/profile/SingletonSocket"
}

wait_for_mcp() {
    local i
    for i in $(seq 1 "$MCP_WAIT_SECONDS"); do
        # Poll BrowserOS directly so the relay does not log refused connections.
        if /usr/local/bin/healthcheck.sh "http://127.0.0.1:${BROWSEROS_PROXY_PORT}/mcp" >/dev/null 2>&1; then
            if ! /usr/local/bin/healthcheck.sh >/dev/null 2>&1; then
                log "warning: BrowserOS MCP is up but the relay on :${MCP_PORT} does not answer"
                return 0
            fi
            log "ready: MCP http://0.0.0.0:${MCP_PORT}/mcp, noVNC http://0.0.0.0:${NOVNC_PORT}/ (after ${i}s)"
            return 0
        fi
        sleep 1
    done
    log "warning: MCP not answering after ${MCP_WAIT_SECONDS}s; check noVNC on :${NOVNC_PORT}"
}

run_services() {
    mkdir -p "$DATA_DIR/profile" "${BROWSERCLAW_DIR:-$DATA_DIR/browserclaw}"
    seed_profile
    clear_profile_lock

    local pids=()

    log "starting Xvfb :${DISPLAY_NUM} (${SCREEN_SIZE})"
    Xvfb ":${DISPLAY_NUM}" -screen 0 "$SCREEN_SIZE" -nolisten tcp -ac &
    pids+=($!)
    wait_for_x
    export DISPLAY=":${DISPLAY_NUM}"

    local width height
    width="$(cut -dx -f1 <<<"$SCREEN_SIZE")"
    height="$(cut -dx -f2 <<<"$SCREEN_SIZE")"
    local flags=(
        --no-first-run
        --no-default-browser-check
        --disable-browseros-server-updater
        "--browseros-proxy-port=${BROWSEROS_PROXY_PORT}"
        "--browseros-server-port=${BROWSEROS_SERVER_PORT}"
        "--browseros-cdp-port=${BROWSEROS_CDP_PORT}"
        "--user-data-dir=$DATA_DIR/profile"
        "--window-size=${width},${height}"
        "--window-position=0,0"
        --start-maximized
    )
    if [ "${BROWSER_NO_SANDBOX:-1}" = 1 ] || [ "$(id -u)" = 0 ]; then
        flags+=(--no-sandbox)
    fi
    # BROWSER_ARGS: extra flags, whitespace-separated.
    local extra=()
    read -r -a extra <<<"${BROWSER_ARGS:-}"

    log "starting BrowserOS neo"
    browserclaw "${flags[@]}" "${extra[@]}" "$@" &
    pids+=($!)

    log "starting x11vnc"
    x11vnc -display "$DISPLAY" -rfbport "$VNC_PORT" -localhost -forever -shared -nopw -quiet &
    pids+=($!)

    log "starting noVNC on :${NOVNC_PORT}"
    websockify --web /usr/share/novnc "0.0.0.0:${NOVNC_PORT}" "127.0.0.1:${VNC_PORT}" &
    pids+=($!)

    log "starting MCP relay :${MCP_PORT} -> 127.0.0.1:${BROWSEROS_PROXY_PORT}"
    mkdir -p /tmp/nginx
    sed -e "s/@MCP_PORT@/${MCP_PORT}/g" -e "s/@UPSTREAM@/127.0.0.1:${BROWSEROS_PROXY_PORT}/g" \
        /etc/vibepod-browser/mcp.conf.template >/tmp/nginx/mcp.conf
    nginx -e stderr -c /tmp/nginx/mcp.conf -g 'daemon off;' &
    pids+=($!)

    wait_for_mcp &

    local status=0
    wait -n "${pids[@]}" || status=$?
    log "a service exited (status ${status}); stopping container"
    exit 1
}

if [ "$(id -u)" = 0 ] && [ "${VIBEPOD_BROWSER_DROPPED:-}" != 1 ]; then
    setup_user_and_drop "$@"
fi
run_services "$@"
