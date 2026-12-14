# Architecture

Current state of the system. The reasons behind it live in [DECISIONS.md](DECISIONS.md); cite
D-numbers here instead of repeating rationale.

## System Overview

```
 host / vibepod-network                       container vibepod-browser
 ─────────────────────                        ──────────────────────────────────────────────
 agent ── http://vibepod-browser:9201/mcp ──▶ nginx :9201 ──Host rewrite──▶ 127.0.0.1:9010
                                                                             browserclaw MCP proxy
                                                                                 │
                                                                                 ▼
                                                                  browseros-claw-server :9210
                                                                                 │ CDP :9110
                                                                                 ▼
 human ── http://127.0.0.1:6080/ ───────────▶ websockify/noVNC :6080 ──▶ x11vnc :5900 ──▶ Xvfb :99
                                                                         (browserclaw window)
                                              /data (volume): profile/, browserclaw/
```

`tini` → `entrypoint.sh` starts the processes and exits when any of them exits (D003). Locally it
runs with `docker compose up` (D017). Images are published to Docker Hub as `vibepod/browser`.

---

## Container

### Stack
| Component | Technology | Version |
|-----------|-----------|---------|
| Base image | `debian:trixie-slim` (D004) | Debian 13 |
| Browser | BrowserOS neo, package `browserclaw` (D001, D005) | 0.52.1.1 (Chromium 155.0.8318.26) |
| MCP server | `browseros-claw-server` (Rust, rmcp), spawned by the browser | 0.0.93 |
| Display | Xvfb, x11vnc, noVNC + websockify (D006) | trixie packages |
| MCP relay | nginx (D008) | trixie package |
| Init / user switch | tini, gosu (D010) | trixie packages |

### Processes and Ports
| Process | Listens on | Exposed |
|---------|-----------|---------|
| `Xvfb :99` | X socket `/tmp/.X11-unix/X99` | no |
| `browserclaw`: MCP proxy / claw server / CDP (D007) | `127.0.0.1:9010` / `9210` / `9110` | no |
| `x11vnc` | `127.0.0.1:5900` | no |
| `websockify` + noVNC | `0.0.0.0:6080` | yes (D012) |
| `nginx` MCP relay | `0.0.0.0:9201` | yes (D012) |

### MCP Endpoint
| Method | Path | Purpose |
|--------|------|---------|
| POST | `/mcp` | JSON-RPC requests (`initialize`, `tools/list`, `tools/call`, …); responses as SSE |
| GET | `/mcp` | Server-to-client event stream (needs `Mcp-Session-Id`) |
| DELETE | `/mcp` | Close a session |

Requests need `Content-Type: application/json` and `Accept: application/json, text/event-stream`
(D015). The server lists 27 tools, among them `tabs`, `navigate`, `snapshot`, `act`, `read`,
`run`, `screenshot` and `name_session`.

### Configuration (environment)
| Variable | Default | Used by |
|----------|---------|---------|
| `USER_UID` / `USER_GID` | `1000` | entrypoint user setup (D010) |
| `DATA_DIR` | `/data` | entrypoint (D011) |
| `BROWSERCLAW_DIR` | `/data/browserclaw` | claw server state (D011) |
| `CLAW_ANALYTICS_ENABLED` | `false` | claw server analytics (D013) |
| `SCREEN_SIZE` | `1920x1080x24` | Xvfb, window size |
| `MCP_PORT` / `NOVNC_PORT` | `9201` / `6080` | relay / noVNC |
| `BROWSER_NO_SANDBOX` | `1` | `--no-sandbox` (D009) |
| `BROWSER_ARGS` | empty | extra browser flags |
| `MCP_WAIT_SECONDS` | `90` | startup readiness warning (D015) |
| `DISPLAY_NUM` | `99` | Xvfb display |

Build args: `BROWSEROS_RELEASE_TAG`, `BROWSEROS_VERSION`, `BROWSEROS_SHA256` (D005).

### Persistent Data (`/data`)
| Path | Content | Written by |
|------|---------|-----------|
| `profile/` | Chromium profile: cookies, logins, prefs | browser; seeded once by the entrypoint (D011) |
| `profile/.browseros/config.json` | Port and flag config passed to the claw server | browser |
| `browserclaw/` | Claw server state: `browserclaw.sqlite`, `runtime.json`, `logs/`, `replays/`, `analytics.json` | claw server |

### Directory Structure
```
Dockerfile                    image build (D004, D005, D013, D019)
entrypoint.sh                 user setup, seed, lock cleanup, process start/supervision
healthcheck.sh                MCP initialize + session delete (D015)
nginx/mcp.conf.template       MCP relay config (D008)
policies/vibepod.json         Chromium managed policy (D013)
skills/browseros-neo/         upstream agent skill + provenance (D014)
compose.yml, .env.example     compose setup (D017)
tests/smoke.sh                host-side end-to-end test (D020)
.github/workflows/            ci.yml (lint, smoke), publish-image.yml (Docker Hub)
docs/                         PRD, ARCHITECTURE, DECISIONS, features.json
```

---

## Deployment

- **Local**: `docker network create vibepod-network`, then `docker compose up -d --build`. MCP at
  `http://127.0.0.1:9201/mcp` (host) or `http://vibepod-browser:9201/mcp` (vibepod-network), noVNC
  at `http://127.0.0.1:6080/`.
- **CI**: `ci.yml` runs shellcheck, hadolint, a JSON check and `tests/smoke.sh` on push and PR.
  `publish-image.yml` runs the smoke test on a published GitHub release, then pushes
  `vibepod/browser:<semver>` and `:latest` for `linux/amd64`. It needs `DOCKERHUB_USERNAME` /
  `DOCKERHUB_TOKEN`.
- **Agent side**: MCP config per agent, the agent skill, and the vibepod-proxy allow rule are
  described in `README.md` (D002, D014, D021).
