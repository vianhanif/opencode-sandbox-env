# opencode-sandbox-env

A lightweight AI-agent sandbox for a Tencent Cloud VPS: **Firstmate** (agent distro / orchestration) + **OpenCode** (coding harness, browser + TUI) + **9router** (model routing). Replaces the bloated Hermes deployment.

## Architecture

```
Browser ──HTTPS──> opencode.<domain> ──Cloudflare Tunnel──> Caddy ──> 127.0.0.1:4096
                                                                         │
                                                              OpenCode Web/backend
                                                                         │
                                                                    FIRSTMATE
                                                              ┌──────────┼──────────┐
                                                          OpenCode   OpenCode   OpenCode
                                                          worker A   worker B   worker C
                                                              └──────────┼──────────┘
                                                                      9router
                                                              DeepSeek / Gemini / Grok
```

- **One container**: the crew is tmux windows inside a single OpenCode container, not separate worker containers.
- **Two interfaces, one backend**: browser (`opencode serve :4096`, V2 API + web UI) is the captain/observation console; tmux + SSH are the operational/debug surface. Both attach to the same OpenCode server (`opencode --server http://127.0.0.1:4096`).
- **Firstmate AGENTS.md is the sole authority**; the `agents` repo (github.com/vianhanif/agents) is used only as a supplementary skill pack (`planner`, `coder`, `review`, `tester`, `analyzer`).
- **9router** routes all model traffic (models `General` / `Balanced` / `Deep-Thinker`, auth via `ROUTER9_API_KEY`).

## Repository layout

| Path | Purpose |
|---|---|
| `Dockerfile` | Node base + Firstmate (pinned SHA) + OpenCode + CLIs (git, tmux, gh, glab, awscli) |
| `docker-compose.yml` | `opencode` + `caddy` + `cloudflared` stack |
| `docker-compose.vps.yml` | VPS override — joins the existing external `9router_9router-net` |
| `config/` | Firstmate config (`backend`, `crew-harness`, `crew-dispatch.json`, `mcp.json`) + OpenCode 9router provider (`opencode.json`) |
| `env/opencode.env.example` | Container runtime env (credentials, 9router keys, OpenCode password) |
| `.env.example` | Deployment-level env (domain, tunnel token, VPS access) |
| `proxy/Caddyfile` | Reverse proxy → `opencode:4096` (SSE-safe `flush_interval -1`) |
| `scripts/entrypoint.sh` | Seed-on-first-boot, start tmux session + `opencode web` |
| `scripts/backup.sh` | Snapshot-style `create` / `list` / `restore` of the runtime `data/` tree |
| `.github/workflows/deploy.yml` | Build → smoke test → switch → rollback-on-failure pipeline |

## Quick start (VPS)

1. Clone the repo onto the VPS into `/opt/opencode-sandbox`.
2. Create the runtime env files (never commit real secrets):
   ```bash
   cp .env.example .env
   cp env/opencode.env.example env/opencode.env
   # fill in OPENCODE_DOMAIN, CLOUDFLARED_TOKEN, ROUTER9_*, GH_TOKEN, GITLAB_TOKEN, AWS_*, OPENCODE_SERVER_PASSWORD, TENCENT_*
   ```
3. Provision the data dirs:
   ```bash
   mkdir -p data/projects data/data data/state data/config data/scratchpad data/sessions data/ssh
   ```
4. Start the stack:
   ```bash
   docker compose -f docker-compose.yml -f docker-compose.vps.yml up -d --build
   ```
5. Open `https://opencode.<domain>` in a browser; auth uses `OPENCODE_SERVER_PASSWORD`.

## CI/CD

The deploy workflow (`deploy.yml`) runs on push to `master` (plus `workflow_dispatch` / `repository_dispatch`):

1. Syncs `Dockerfile`, `config/`, `env/`, `scripts/`, `proxy/`, compose files to the VPS.
2. Builds a fresh image (Firstmate ref resolved from `main` unless overridden; SHA-pinned for reproducibility).
3. **Smoke-tests** the new image in an isolated container (`smoke-opencode`, port 4097): `gh auth status`, tmux session up, `opencode web` health.
4. Switches the production stack, verifies containers + health, prunes old images.
5. **Rolls back to the previous image** on any failure.

Required GitHub secrets: `TENCENT_HOST`, `TENCENT_USER`, `TENCENT_SSH_KEY`, `OPENCODE_DOMAIN`, `CLOUDFLARED_TOKEN`, `OPENCODE_SERVER_PASSWORD`, `ROUTER9_GATEWAY_KEY`, `ROUTER9_API_KEY`, `GH_TOKEN`. The workflow refuses to run if any of `OPENCODE_DOMAIN`, `CLOUDFLARED_TOKEN`, `OPENCODE_SERVER_PASSWORD`, `ROUTER9_GATEWAY_KEY`, `ROUTER9_API_KEY` or `GH_TOKEN` is empty.

Before the stack is recreated, the pipeline runs `scripts/backup.sh create --keep 5`; a failed snapshot aborts the deploy.

## Connecting a client (V2)

The image pin (`ARG OPENCODE_VERSION`) must match the client's major version: V1→V2 is a
breaking server-API change, and a V2 client cannot attach to a V1 server.

```bash
# one-time link for the desktop app / browser (5-min expiry)
docker exec opencode opencode pair --url https://opencode.<domain>

# CLI against the public server
OPENCODE_PASSWORD=<pw> opencode --server https://opencode.<domain>

# CLI against the loopback mapping over SSH
ssh -L 4096:127.0.0.1:4096 <host>
OPENCODE_PASSWORD=<pw> opencode --server http://127.0.0.1:4096
```

Paste the pair link into the desktop app's **server address** field. Auth is HTTP Basic with
the username `opencode` and `OPENCODE_PASSWORD`.

## Security notes

- Never commit `.env` or `env/*.env` — templates only.
- **No service publishes a host port.** Ingress is `cloudflared` (outbound tunnel) → `opencode-caddy:80` → `opencode:4096` on the internal network; `opencode` itself binds loopback only (`127.0.0.1:4096`) for `ssh -L`. The sole listener on the public IP is `sshd`.
- The tunnel is **token-managed**: define the public hostname (`opencode.<domain>` → `http://opencode-caddy:80`) in the Cloudflare dashboard. There is no local `config.yml` ingress to drift.
- `no-new-privileges` on every service; `cap_drop: ALL` on `opencode` and `cloudflared` (they never bind privileged ports).
- Credentials (GH_TOKEN, GITLAB_TOKEN, AWS_*) are injected at runtime from `env/opencode.env` (mode 600), never baked into the image.
- `./data/ssh` is mounted read-only; the container cannot rewrite its keys.
- Perimeter is the Cloudflare tunnel (no public 80/443) + HTTP Basic auth (`opencode` /
  `OPENCODE_PASSWORD`). A Zero Trust Access gate was tried and removed: its SSO redirect
  blocks non-browser clients (desktop app / CLI). If a perimeter layer for API clients is
  ever needed, use a Cloudflare WAF/IP rule or an Access service token, not an SSO app.
- A `permissions` block denies the agent editing its own config (`~/.config/**`), the ssh
  dir, and the common env-dump primitives (`printenv`, `env`, `cat /proc/*/environ`).
  This is a speed bump, not a boundary — the real containment is scoped credentials.

## Backup & restore

`./data` holds everything the image does not (OpenCode sessions, firstmate state/config, projects, scratchpad, ssh keys), so it gets snapshot treatment:

```bash
scripts/backup.sh create --keep 5      # archive + verify + prune to newest 5
scripts/backup.sh list                 # size/date of each archive
scripts/backup.sh restore <archive>    # checksum-checked, moves data aside, restarts
```

- Archives land in `backups/` (gitignored) with a `SHA256SUMS` entry; each is gzip-tested and every SQLite file is replaced by a `sqlite3 .backup` copy that passes `PRAGMA integrity_check`.
- `restore` refuses to run on a missing or mismatched checksum, keeps the previous tree as `data.pre-restore-<ts>/`, and prints the exact rollback command.
- Retention mirrors a cloud snapshot quota: newest N kept, older removed.
- What is deliberately excluded: the repo itself (git) and the image (rebuildable).

## License

MIT