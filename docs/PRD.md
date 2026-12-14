# PRD - Product Requirements Document

## Product: vibepod-browser

A preconfigured BrowserOS neo container that any MCP-capable coding agent can drive, published as
`vibepod/browser`.

## Problem Statement

Agents in VibePod containers need a real browser: one that renders pages, keeps logins and lets a
human watch or step in. BrowserOS neo provides agent-grade MCP tools, but it is a desktop
application. Its MCP endpoint is loopback-only, and getting it to run in Docker takes
non-obvious fixes (glibc, sandbox, ports, Host header, profile lock). vibepod-browser packages all
of that so connecting an agent is one config entry.

## Target Users

- **VibePod users**: start the browser next to their agents and sign into sites once, through
  noVNC.
- **Coding agents** (Claude Code, Codex, OpenCode, Gemini CLI, pi, …): use the browser over MCP
  as `http://vibepod-browser:9201/mcp`.

## Core Scope

### Browser runtime
- BrowserOS neo on a virtual display in one container, with a pinned version (D001, D003, D005).
- Starts without onboarding or first-run UI. Telemetry off (D011, D013).

### Agent access
- MCP (streamable HTTP) on port 9201, reachable from `vibepod-network` (D007, D008).
- Upstream agent skill shipped for installation into agents (D014).
- Setup snippets for common agents in `README.md` (D002, D021).

### Human access
- noVNC on port 6080 to watch agents, sign in and take over (D006).

### Operations
- All state in one `/data` volume that survives restarts and recreation (D011, D016).
- `compose.yml` in the vibepod-board style; plain `docker run` documented too (D017).
- Health check that proves MCP works end to end (D015).

## Out of Scope

- vibepod-cli integration (`vp browser`, auto-injecting MCP config) (D002).
- A built-in LLM agent; neo has none (D001).
- Routing the browser's own web traffic through vibepod-proxy.
- Authentication on MCP or noVNC (D012).
- Headless mode (D006) and arm64 images (D019).

## Non-Functional Requirements

- **Security**: localhost-only publishing by default (D012). The container is the isolation
  boundary because Chromium's sandbox is off (D009).
- **Performance**: MCP ready within a few seconds of start (measured: 2 s). The health check allows
  120 s on first start.
- **Operability**: a reproducible build pinned by version and sha256 (D005). Any failed process
  restarts the container (D003). Verified by `tests/smoke.sh` (D020).
