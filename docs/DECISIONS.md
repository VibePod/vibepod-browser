# Architecture & Implementation Decisions

This log records key decisions and why they were made. Entries are append-only: never renumber
or rewrite them. To reverse a decision, add a new entry that supersedes it, and mark the old
heading `(superseded by Dxxx)`.

---

## D001: Package BrowserOS neo, MCP Only

**Date**: 2026-12-14
**Decision**: The image packages BrowserOS **neo** (Debian package `browserclaw`), not classic
BrowserOS. It exposes only neo's MCP server; there is no built-in LLM agent and no
`BROWSEROS_LLM_*` configuration.

**Rationale**: Static analysis of the neo v0.52.1.1 `.deb` found no LLM provider code in the
bundled extension or the `browseros-claw-server` sidecar. The `browseros.providers` /
`browseros.third_party_llm.*` prefs belong to Chromium's side-panel chat. Bring-your-own-LLM exists
only in classic BrowserOS, whose last release is v0.51.0 (2026-10-05); every later GitHub release
is neo. Shipping classic, or both editions behind a build arg, was rejected: classic appears
superseded, and two editions would double the testing.

**Consequence**: The external agent (Claude Code, Codex, pi, …) is the only "brain"; the browser
is its hands. The original design's env-var LLM seeding was dropped.

---

## D002: Image and Docs Only, No vibepod-cli Integration

**Date**: 2026-12-14
**Decision**: This repo ships the `vibepod/browser` image, a `compose.yml` and per-agent MCP
snippets in `README.md`. It adds no `vp browser …` command and does not inject the MCP server into
agent configs on `vp run`.

**Rationale**: The user's choice: a usable image first, with no change to the vibepod-cli repo.
Wiring MCP by hand is one config entry per agent.

**Consequence**: Each agent's MCP config is edited manually (see `README.md` → Connect an agent).
Auto-wiring through vibepod-cli would be a separate, later project.

---

## D003: One Container, Bash Entrypoint, Fail Fast

**Date**: 2026-12-14
**Decision**: One container runs all five processes (Xvfb, `browserclaw`, x11vnc,
websockify/noVNC, the nginx MCP relay). `tini -g` is PID 1, and `entrypoint.sh` starts the
processes in order, then `wait -n`s on their PIDs. If any one exits, the container exits non-zero.

**Rationale**: The processes share a display and loopback ports and are useless apart, so separate
containers would add networking with no gain. supervisord was rejected: restarting one process
inside a half-broken container hides failures; Docker's restart policy already restarts the whole
unit.

**Consequence**: A crash of any process restarts everything, the browser included. Use
`restart: unless-stopped` (or the `docker run --restart` equivalent).

---

## D004: Base Image debian:trixie-slim

**Date**: 2026-12-14
**Decision**: The base image is `debian:trixie-slim`, not `debian:bookworm-slim`.

**Rationale**: The MCP sidecar `browseros-claw-server` needs glibc ≥ 2.38 (`GLIBC_2.38` and
`GLIBC_2.39` symbols); bookworm ships 2.36. The `.deb`'s `Depends: libc6 (>= 2.31)` understates
this, so apt does not catch it.

**Consequence**: Package names follow trixie (e.g. `nginx` is the small core build). A newer
BrowserOS may raise the glibc floor again; check before bumping.

---

## D005: Pin the BrowserOS .deb by Version and Checksum

**Date**: 2026-12-14
**Decision**: The `Dockerfile` downloads
`BrowserOS_neo_v${BROWSEROS_VERSION}_amd64.deb` from the GitHub release
`${BROWSEROS_RELEASE_TAG}` and verifies `${BROWSEROS_SHA256}`. The browser runs with
`--disable-browseros-server-updater`.

**Rationale**: The CDN URL in BrowserOS's docs (`cdn.browseros.com/download/BrowserOS_neo.deb`)
always serves the latest build, so builds would not be reproducible. The GitHub releases carry
versioned files. With the updater off, the sidecar version stays the one that was tested.

**Consequence**: Upgrading means bumping three build args and refreshing
`skills/browseros-neo/SKILL.md` (see D014). Updates never arrive on their own.

---

## D006: GUI via Xvfb, x11vnc and noVNC

**Date**: 2026-12-14
**Decision**: BrowserOS runs headed on a virtual X display (`Xvfb :99`). x11vnc shares it on
`127.0.0.1:5900`, and websockify serves noVNC on `0.0.0.0:6080`. `/` redirects to
`vnc.html?autoconnect=1&resize=scale`.

**Rationale**: Users must see what agents do and sign into sites by hand; agents then reuse those
sessions. Headless Chromium was rejected: neo's MCP stack runs inside the browser, and headless
mode offers no human view. A KasmVNC/linuxserver base image was rejected as large (about 1 GB) and
opinionated, with its own init and user model.

**Consequence**: Raw VNC (5900) is not published. Only the web client is available. The browser
logs harmless dbus errors because there is no session bus.

---

## D007: Pin BrowserOS Ports 9010 / 9210 / 9110

**Date**: 2026-12-14
**Decision**: The entrypoint starts the browser with `--browseros-proxy-port=9010`,
`--browseros-server-port=9210` and `--browseros-cdp-port=9110`. The relay (D008) targets the
proxy port, 9010.

**Rationale**: BrowserOS's docs give the MCP endpoint as `127.0.0.1:9200`, but the first run on a
host showed this Linux build using proxy 9010, server 9210 and CDP 9110 (prefs
`browseros.server.*`, `/data/browserclaw/runtime.json` → `http://127.0.0.1:9010`). Both 9010 and
9210 answer `/mcp`. The proxy is the documented entry point. Passing the observed defaults
explicitly keeps them from moving between versions or restarts.

**Consequence**: Only 9201 (relay) and 6080 (noVNC) leave the container. CDP stays internal.

---

## D008: MCP Relay via nginx With Host Rewrite

**Date**: 2026-12-14
**Decision**: nginx listens on `0.0.0.0:${MCP_PORT}` (default 9201) and proxies to
`127.0.0.1:9010` with `proxy_set_header Host 127.0.0.1:9010`, `proxy_buffering off` and 1 h read
and send timeouts. The config is rendered from `nginx/mcp.conf.template` at startup.

**Rationale**: BrowserOS listens on loopback only, and its MCP server (Rust `rmcp`) rejects any
non-localhost `Host` header with `403 Forbidden: Host header is not allowed` (DNS-rebinding
protection). The first relay, socat, forwarded TCP unchanged, so every client on `vibepod-network`
(`Host: vibepod-browser:9201`) was rejected. Setting the pref `browseros.server.allow_remote_in_mcp`
was not pursued: its semantics are undocumented and it may change the bind address. Buffering is
off because streamable HTTP returns SSE.

**Consequence**: The DNS-rebinding protection is effectively bypassed for anyone who can reach
9201; access control is therefore network exposure only (D012). `tests/smoke.sh` sends
`Host: vibepod-browser:9201`, so a regression is caught.

---

## D009: Run Chromium Without Its Sandbox by Default

**Date**: 2026-12-14
**Decision**: `BROWSER_NO_SANDBOX` defaults to `1` (entrypoint, `compose.yml`,
`.env.example`), which adds `--no-sandbox`. Running as root (`USER_UID=0`) always forces it.

**Rationale**: The first run on a host aborted with `FATAL … No usable sandbox!` (SIGTRAP, exit
133). Docker's default seccomp profile and Ubuntu 23.10+'s AppArmor userns restriction block both
the user-namespace sandbox and the setuid `chrome_sandbox` (which would need `CAP_SYS_ADMIN`).
Playwright and Puppeteer images make the same choice. Adding `CAP_SYS_ADMIN` or a custom seccomp
profile by default was rejected as broader exposure than the sandbox it restores.

**Consequence**: The container is the isolation boundary. A compromised renderer has the browser
user's access inside the container, which includes the profile and its logins. `BROWSER_NO_SANDBOX=0`
works only if the runtime allows user namespaces (documented in `README.md` → Security).

---

## D010: Dynamic Runtime User From USER_UID / USER_GID

**Date**: 2026-12-14
**Decision**: As root, the entrypoint creates user `browser` (HOME `/home/browser`) with
`USER_UID`/`USER_GID` (default 1000:1000), chowns `/data`, then re-executes itself through `gosu`.
The marker env var `VIBEPOD_BROWSER_DROPPED=1` keeps it from looping.

**Rationale**: This matches the vibepod agent images' dynamic-user pattern, so bind-mounted state
stays owned by the host user. `gosu` is used for the same reason (the agent images use it);
`setpriv`, in the original design, was dropped for consistency.

**Consequence**: Compose cannot evaluate `id -u`, so `.env` must carry the host UID/GID. With the
default named volume this only affects ownership inside the volume.

---

## D011: Single /data Volume and First-Start Profile Seed

**Date**: 2026-12-14
**Decision**: All state lives under `/data`: the Chromium profile in `/data/profile`
(`--user-data-dir`), and sidecar state in `/data/browserclaw` (`BROWSERCLAW_DIR`). When
`/data/profile/Default/Preferences` does not exist, the entrypoint writes one with
`browseros.onboarding_completed=true`, `browser.check_default_browser=false` and
`browser.has_seen_welcome_page=true`. An existing profile is never modified.

**Rationale**: One volume makes backup, reset (`docker compose down -v`) and migration trivial.
Without `BROWSERCLAW_DIR`, the sidecar writes to `~/.browserclaw`, which is lost with the
container. The seed lets MCP come up without anyone clicking through onboarding (MCP answered 2 s
after the first host start). Writing it only once keeps changes made in the UI.

**Consequence**: To re-seed, delete `/data/profile/Default/Preferences` (or the whole volume).
Chromium itself writes `/data/profile/.browseros/config.json` and `runtime.json`.

---

## D012: No Authentication; Publish on Localhost Only

**Date**: 2026-12-14
**Decision**: Neither MCP (9201) nor noVNC (6080) has authentication. `compose.yml` publishes both
on `${BIND_ADDRESS:-127.0.0.1}`, and the `README` shows `-p 127.0.0.1:…` only. Containers reach
MCP over `vibepod-network` as `vibepod-browser:9201`.

**Rationale**: BrowserOS offers no auth on MCP, and agents on `vibepod-network` must connect
without extra configuration. Adding a token proxy or a VNC password would be scope beyond D002.
Binding to localhost keeps the default safe on shared hosts.

**Consequence**: Anyone who can reach port 9201 controls a browser signed into the user's accounts.
Remote access goes through an SSH tunnel. `BIND_ADDRESS=0.0.0.0` is an explicit opt-out.

---

## D013: Telemetry Off by Policy and Environment

**Date**: 2026-12-14
**Decision**: `/etc/chromium/policies/managed/vibepod.json` disables metrics, URL-keyed data
collection, the default-browser check, promotional tabs, background mode, browser sign-in and
sync. The image sets `CLAW_ANALYTICS_ENABLED=false`, which the sidecar inherits from the browser.

**Rationale**: The binary reads policies from `/etc/chromium/policies`. The sidecar's PostHog
analytics (`us.i.posthog.com`) is controlled by `CLAW_ANALYTICS_ENABLED`, found in the binary.
Browser sign-in and sync are off because the profile belongs to the agents, not a Google account.

**Consequence**: Whether `CLAW_ANALYTICS_ENABLED=false` actually disables analytics is
**unverified**. Check `/data/browserclaw/analytics.json` and the sidecar log.

---

## D014: Ship the Upstream Agent Skill Verbatim

**Date**: 2026-12-14
**Decision**: `skills/browseros-neo/SKILL.md` is copied unchanged from the `.deb`
(`/usr/lib/browserclaw/BrowserClawServer/default/resources/skills/browserclaw/SKILL.md`), with its
provenance in `skills/browseros-neo/README.md`. The image does not install it into agents.

**Rationale**: BrowserOS's own guidance (tool choice, `run` scripts, tab etiquette) makes agents
use the 27 MCP tools far better, and it tracks the pinned version. Rewriting it would drift from
upstream.

**Consequence**: Users copy it to their agent's skill directory (`$CLAUDE_CONFIG_DIR/skills/`,
`~/.agents/skills/`). It is refreshed with every BrowserOS bump (D005).

---

## D015: Health Check Is an MCP Initialize That Cleans Up

**Date**: 2026-12-14
**Decision**: `healthcheck.sh` POSTs an MCP `initialize` to `http://127.0.0.1:${MCP_PORT}/mcp`
(through the relay) and passes on HTTP 200. It then sends `DELETE` with the returned
`Mcp-Session-Id`. The entrypoint's startup wait polls `127.0.0.1:9010` directly first, then checks
the relay once.

**Rationale**: An open TCP port proves nothing: an earlier socat relay accepted connections while
BrowserOS was unreachable. Each `initialize` creates a server-side session, so without the
`DELETE` the 30 s health interval would leak sessions. Polling BrowserOS directly at startup avoids
filling the log with refused relay connections.

**Consequence**: The health check covers the whole path, relay included. MCP requests must send
`Content-Type: application/json` and `Accept: application/json, text/event-stream`, or rmcp
answers 415/406.

---

## D016: Clear a Stale Chromium Profile Lock at Startup

**Date**: 2026-12-14
**Decision**: Before launching the browser, the entrypoint deletes `SingletonLock`,
`SingletonCookie` and `SingletonSocket` in `/data/profile`, and the stale `/tmp/.X99-lock`.

**Rationale**: The lock records the hostname. `docker compose up` recreates the container with a
new hostname, and Chromium then refuses the profile ("in use … on another computer"). With no
dialog tool installed, it exits with status 21. One volume serves exactly one container, so a lock
found at startup is always stale.

**Consequence**: Two containers must never share one `/data` volume. Nothing prevents it, and the
lock no longer protects it.

---

## D017: Compose Setup Mirrors vibepod-board

**Date**: 2026-12-14
**Decision**: `compose.yml` defines one `browser` service (`build: .`, image
`vibepod-browser:dev`, `shm_size: 1gb`) on the external network `${VIBEPOD_NETWORK:-vibepod-network}`
with alias `vibepod-browser`, and a named volume `vibepod-browser-data`. Settings come from `.env`
(template `.env.example`, git-ignored).

**Rationale**: It follows the vibepod-board layout, so the same habits and network apply.
`shm_size` avoids tab crashes with Docker's 64 MB `/dev/shm`. A named volume avoids host
ownership problems that a bind mount has.

**Consequence**: The external network must exist (`docker network create vibepod-network`). Ports
differ from board's on purpose (localhost only, D012).

---

## D018: MIT for the Repo, AGPL-3.0 BrowserOS Bundled Unmodified

**Date**: 2026-12-14
**Decision**: The repository's own files are MIT-licensed, like the other vibepod-* repos. The
built image contains BrowserOS (AGPL-3.0, © Felafax, Inc.) unmodified, as stated in `README.md`.

**Rationale**: The scripts and configs are original work and follow the org convention. BrowserOS
is redistributed as a binary without changes (aggregation). The original design's AGPL-3.0 for the
whole repo was dropped for consistency.

**Consequence**: Any patch to BrowserOS itself would bring AGPL source obligations; there is none
today.

---

## D019: amd64-Only Image

**Date**: 2026-12-14
**Decision**: The `Dockerfile` downloads the `_amd64.deb`, and `publish-image.yml` builds
`linux/amd64` only.

**Rationale**: An arm64 `.deb` exists, but it needs its own checksum and an untested platform. The
target hosts are amd64.

**Consequence**: arm64 needs a `TARGETARCH`-based download and a second checksum build arg.

---

## D020: Verification Split Between Sandbox Lint and Host Smoke Test

**Date**: 2026-12-14
**Decision**: In the VibePod sandbox (no container runtime), verification is `shellcheck`,
`hadolint` and JSON/YAML parsing. `tests/smoke.sh` runs on a docker host and in CI: build, run,
wait for healthy, MCP `initialize` + `tools/list` with a network-style `Host` header, noVNC
`vnc.html`, then restart and check persistence.

**Rationale**: The sandbox cannot run containers. The smoke test runs everything inside the
container through `docker exec`, so it needs no published ports and cannot collide with a running
instance.

**Consequence**: Image and runtime behaviour is proven only on a host or in CI. Every runtime
finding so far (D007, D008, D009, D016) came from host runs, not from the sandbox.

---

## D021: Agent Setup Notes for pi-mcp-adapter and the VibePod Proxy Filter

**Date**: 2026-12-14
**Decision**: `README.md` documents two agent-side requirements: pi-mcp-adapter 7.x needs
`"auth": false` on the server entry, and VibePod profiles with `vp proxy filter mode allow` need
`vp proxy filter allow add vibepod-browser`.

**Rationale**: Both failed in practice with misleading errors. Without `auth`, the adapter probes
OAuth and fails with `OAuth credential store unavailable` (no OS keyring in containers). A blocked
proxy request surfaces as `fetch failed`. Neither can be fixed from the browser side, and a server
entry in a project `.mcp.json` additionally needs pi's project trust.

**Consequence**: Long-lived MCP SSE streams through vibepod-proxy have not been tested. If tool
calls hang behind the filter, look there first.

---
