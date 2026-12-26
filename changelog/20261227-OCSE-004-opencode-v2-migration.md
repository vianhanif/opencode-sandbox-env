# OCSE-004 — OpenCode V2 upgrade (desktop app attach)

Date: 2026-12-27
Status: migrated, deployed via CI

## Why

The desktop app / local CLI runs OpenCode **2.6.7** while the sandbox ran **1.18.30 (V1)**.
OpenCode V1→V2 changes the **server API and clients** (intentional breaking change), so a
V2 client cannot attach to a V1 server. The browser worked only because it was served by
the V1 server's own web UI.

## What changed

- `Dockerfile`: V2 CLI is the npm package `@opencode/cli` (the V1 name `opencode-ai`
  stops at 1.19.x). `ARG OPENCODE_VERSION=2.6.7` and `npm i -g @opencode/cli@…`
  (ships linux-x64 / linux-arm64 binaries).
- `scripts/entrypoint.sh`: V1 `opencode web` → V2 **`opencode serve --hostname 0.0.0.0 --port 4096`**;
  the in-container tmux TUI now runs `opencode --server http://127.0.0.1:4096` so it attaches to
  the same server instead of spawning a background service.
- Auth: render `OPENCODE_PASSWORD` (V2 name) alongside `OPENCODE_SERVER_PASSWORD`
  (still accepted). V2 always uses username `opencode`.
- `config/opencode.json`: migrated to native V2 — `providers.<id>.package: aisdk:@ai-sdk/openai-compatible`
  + `settings.baseURL/apiKey`; `mcp.servers.<name>` with `type: remote`, `oauth: false`, Bearer header.

## Connecting the desktop app

V2 pairs a browser/app with a one-time link (5-min expiry):

```bash
docker exec opencode opencode pair --url https://opencode.vianhanif.link
```

Paste the printed link into the desktop app's **server address** field (or open it in a
browser). Links work once; regenerate with `opencode pair` when expired. CLI alternative:
`OPENCODE_PASSWORD=<pw> opencode --server https://opencode.vianhanif.link`.

## Verify

1. `docker inspect opencode --format '{{.State.Health.Status}}'` → `healthy`.
2. `curl -u opencode:<pw> http://127.0.0.1:4096/api/info` → 200 (V2 API).
3. `https://opencode.vianhanif.link` → 401 without creds; web UI loads after pairing.
4. Model round-trip: a prompt via the 9router provider completes.
