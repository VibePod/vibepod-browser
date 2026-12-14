# VibePod Browser

[BrowserOS neo](https://github.com/browseros-ai/BrowserOS) in a container, preconfigured so any
MCP-capable agent (Claude Code, Codex, OpenCode, Gemini CLI, …) can drive a real browser.

- **MCP** (streamable HTTP) on port `9201`, path `/mcp`
- **noVNC** on port `6080`: watch the agent work, or log into sites yourself
- **Persistent state** in `/data`: profile, cookies, logins, BrowserOS session history
- Onboarding skipped, Chromium metrics and BrowserOS analytics off, auto-updater off
  (the BrowserOS version is pinned in the image)

BrowserOS neo has no built-in LLM. Your agent is the brain; the browser is its hands.

## Quick start

```bash
docker network create vibepod-network 2>/dev/null || true
cp .env.example .env    # optional; set USER_UID/USER_GID to `id -u` / `id -g`
docker compose up -d --build
```

Compose joins the shared `vibepod-network` (alias `vibepod-browser`), publishes MCP and noVNC on
`127.0.0.1` only (`BIND_ADDRESS`), and keeps state in the `vibepod-browser-data` volume.

Without compose:

```bash
docker build -t vibepod/browser:latest .
docker run -d --name vibepod-browser \
  --network vibepod-network \
  --shm-size=1g \
  -v "$HOME/.config/vibepod/browser:/data" \
  -e USER_UID="$(id -u)" -e USER_GID="$(id -g)" \
  -p 127.0.0.1:6080:6080 \
  -p 127.0.0.1:9201:9201 \
  --restart unless-stopped \
  vibepod/browser:latest
```

- noVNC: <http://127.0.0.1:6080/>
- MCP from the host: `http://127.0.0.1:9201/mcp`
- MCP from containers on `vibepod-network`: `http://vibepod-browser:9201/mcp`

`docker ps` shows the container as `healthy` once MCP answers (usually within a few seconds; the
health check allows two minutes on first start).

## Connect an agent

Use `http://vibepod-browser:9201/mcp` for agents running in VibePod containers and
`http://127.0.0.1:9201/mcp` for agents on the host.

**Claude Code**

```bash
claude mcp add --scope user --transport http browseros http://vibepod-browser:9201/mcp
```

**Codex** (`~/.codex/config.toml`)

```toml
[mcp_servers.browseros]
url = "http://vibepod-browser:9201/mcp"
```

**OpenCode** (`opencode.json`)

```json
{
  "mcp": {
    "browseros": { "type": "remote", "url": "http://vibepod-browser:9201/mcp", "enabled": true }
  }
}
```

**Gemini CLI** (`~/.gemini/settings.json`)

```json
{
  "mcpServers": {
    "browseros": { "httpUrl": "http://vibepod-browser:9201/mcp" }
  }
}
```

**Anything else:** point the client at the URL above, transport *streamable HTTP*.

**Pi** ([pi-mcp-adapter](https://github.com/nicobailon/pi-mcp-adapter) 7.x, e.g. `~/.pi/agent/mcp.json`)

```json
{
  "mcpServers": {
    "vibepod-browser": {
      "type": "http",
      "url": "http://vibepod-browser:9201/mcp",
      "auth": false,
      "directTools": true
    }
  }
}
```

`"auth": false` is required in containers: without it the adapter probes for OAuth and fails with
`OAuth credential store unavailable` because there is no OS keyring. Servers in a project
`.mcp.json` additionally need project trust and approval in Pi 7.x. Check with
`pi-mcp-adapter doctor`, which should report `vibepod-browser: ok, 27 tools`.

### VibePod proxy filter

If the agent's VibePod profile filters proxy traffic (`vp proxy filter mode allow`), allow the
browser, or MCP fails with `fetch failed` / `403`:

```bash
vp proxy filter allow add vibepod-browser
```

### Agent skill

[`skills/browseros-neo/SKILL.md`](skills/browseros-neo/SKILL.md) is BrowserOS's own guide for
agents: when to use the browser, and how to use its tools (`run`, `snapshot`, `act`, tabs,
session naming). Install it next to the MCP config:

| Agent | Skill directory |
|-------|-----------------|
| Claude Code | `$CLAUDE_CONFIG_DIR/skills/` (default `~/.claude/skills/`) |
| Codex, OpenCode | `~/.agents/skills/` |

```bash
cp -r skills/browseros-neo ~/.agents/skills/
```

## Logging into sites

Open noVNC, sign in to the sites the agent should use, and close nothing: the profile lives in
`/data/profile` and survives restarts. The agent sees the same signed-in browser.

## Configuration

| Variable | Default | Purpose |
|----------|---------|---------|
| `USER_UID` / `USER_GID` | `1000` | Runtime user; match the host so `/data` stays yours. `0` runs as root (forces `--no-sandbox`) |
| `SCREEN_SIZE` | `1920x1080x24` | Virtual display size and depth |
| `MCP_PORT` | `9201` | MCP relay port |
| `NOVNC_PORT` | `6080` | noVNC port |
| `BROWSER_NO_SANDBOX` | `1` | Runs Chromium with `--no-sandbox`; see [Security](#security) before setting `0` |
| `BROWSER_ARGS` | — | Extra browser flags, whitespace-separated |
| `MCP_WAIT_SECONDS` | `90` | How long the entrypoint waits before warning that MCP is not up |
| `BIND_ADDRESS` | `127.0.0.1` | Compose only: host address the ports are published on |
| `VIBEPOD_NETWORK` | `vibepod-network` | Compose only: external network to join |

`--shm-size=1g` avoids Chromium tab crashes with Docker's default 64 MB `/dev/shm`.

### Layout of `/data`

| Path | Content |
|------|---------|
| `/data/profile` | Chromium profile (cookies, logins, settings) |
| `/data/browserclaw` | BrowserOS server state (session history, audit, logs) |

To start fresh, stop the container and delete the host directory, or with compose run
`docker compose down -v`.

## Security

Neither MCP nor noVNC has authentication. Anyone who can reach port `9201` controls a browser
that is signed into your accounts. Publish ports on `127.0.0.1` only (as above), or don't publish
them at all and use `vibepod-network`.

Chromium runs with `--no-sandbox` by default. Its sandbox needs user namespaces or a setuid
helper with `CAP_SYS_ADMIN`; Docker's default seccomp profile and the AppArmor userns restriction
on Ubuntu 23.10+ hosts block both, and Chromium aborts with `No usable sandbox!` (exit 133).
Here the container is the isolation boundary: a compromised renderer gets the browser user's
access inside the container, which includes the profile and its logins, but not the host.
`BROWSER_NO_SANDBOX=0` only works if the runtime allows user namespaces for the container (for
example a seccomp profile that permits `clone`/`unshare` with `CLONE_NEWUSER`, and no AppArmor
userns restriction on the host).

## How it works

`entrypoint.sh` creates a user matching `USER_UID`/`USER_GID`, drops privileges with `gosu`, and
starts:

| Process | Listens on |
|---------|------------|
| `Xvfb :99` | — |
| `browserclaw` (BrowserOS neo): MCP proxy / claw server / CDP | `127.0.0.1:9010` / `9210` / `9110` |
| `x11vnc` | `127.0.0.1:5900` |
| `websockify` + noVNC | `0.0.0.0:6080` |
| `nginx` relay to `127.0.0.1:9010` | `0.0.0.0:9201` |

BrowserOS only listens on loopback and rejects requests whose `Host` header is not localhost
(DNS-rebinding protection). The nginx relay makes MCP reachable from other containers and rewrites
`Host` to `127.0.0.1:9010`; it does not buffer, so MCP's SSE streams pass straight through.
If any process exits, the container exits and the restart policy brings it back.

## Design docs

Why things are the way they are: [docs/DECISIONS.md](docs/DECISIONS.md) (decision log),
[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) (current state), [docs/PRD.md](docs/PRD.md) (scope).

## Upgrading BrowserOS

The `.deb` is pinned by three build args in the `Dockerfile`: `BROWSEROS_RELEASE_TAG`,
`BROWSEROS_VERSION`, `BROWSEROS_SHA256`. Releases are listed at
<https://github.com/browseros-ai/BrowserOS/releases> (neo builds are tagged `browserclaw/…`).
After bumping, refresh `skills/browseros-neo/SKILL.md` from the package
(`/usr/lib/browserclaw/BrowserClawServer/default/resources/skills/browserclaw/SKILL.md`) and run
the smoke test. The image is amd64 only for now.

## Testing

```bash
tests/smoke.sh                       # build, run, MCP initialize + tools/list, noVNC, restart
BROWSER_NO_SANDBOX=0 tests/smoke.sh  # try Chromium's own sandbox (needs the runtime changes above)
```

## License

The files in this repository are MIT-licensed (see `LICENSE`). The image bundles BrowserOS,
which is licensed under AGPL-3.0 (© Felafax, Inc.), unmodified; see the
[BrowserOS repository](https://github.com/browseros-ai/BrowserOS) for its source.
