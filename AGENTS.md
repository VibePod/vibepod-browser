# vibepod-browser

BrowserOS neo in a container (`vibepod/browser`), with MCP on `:9201` and noVNC on `:6080`. Usage
is in `README.md`.

## Documentation

Detailed project documentation lives in `docs/`:
- **[docs/PRD.md](docs/PRD.md)**: product requirements and scope
- **[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)**: processes, ports, configuration, data layout, file structure
- **[docs/DECISIONS.md](docs/DECISIONS.md)**: decision log (D-numbers, append-only)
- **[docs/features.json](docs/features.json)**: per-feature endpoints/components/status

When making architectural decisions or implementing features, keep these current:
- Add a `DECISIONS.md` entry with the next D-number (highest existing + 1) using the
  Date / Decision / Rationale / Consequence format. Never renumber or rewrite old entries; to
  reverse one, add a new entry that supersedes it and mark the old heading `(superseded by Dxxx)`.
- Add or update the feature's `features.json` entry (status, endpoints, components, and the
  `decisions` it relates to).
- Update `ARCHITECTURE.md` when processes, ports, configuration or structure change, citing
  D-numbers instead of repeating rationale.

## Working notes

- The VibePod sandbox has no container runtime: verify with `shellcheck`, `hadolint` and
  `jq`; image behaviour is only proven by `tests/smoke.sh` on a docker host (D020).
- Bumping BrowserOS: update the three `BROWSEROS_*` build args, refresh
  `skills/browseros-neo/SKILL.md` from the package, and re-check ports, glibc floor and the
  `Host` check (D004, D005, D007, D008, D014).
- Commit messages: subject line only.
