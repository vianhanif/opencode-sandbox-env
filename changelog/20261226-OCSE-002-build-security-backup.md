# OCSE-002 — Readiness hardening: build, security, backup

Date: 2026-12-26
Status: ready to deploy (pending GitHub secrets + Cloudflare tunnel route)

Pre-deploy review of `opencode-sandbox-env` against the live Tencent box surfaced
one build blocker, one exposure, and one CI gap. Fixed here, plus a snapshot-style
backup/restore for the runtime data.

## Build (maintainable)

- **Blocker fixed — Dockerfile `--depth 50` clone could not checkout the pinned
  `FIRSTMATE_REF`.** Measured: pin `b182d0f` is **711 commits** behind `firstmate`
  HEAD (2026-09-13 vs 2026-12-17), so `git checkout` failed in any shallow clone.
  The clone is now `--single-branch` full-history (~65 MB) with an explicit
  `--detach` checkout and a `rev-parse --verify` guard that fails the build loudly.
- `docker-compose.yml`: explicit `image: opencode-sandbox:latest` (was implicit),
  `cloudflared` pinned to `2026.12.2` (was `:latest`, now matches the 9router stack),
  and a `healthcheck` on `opencode` (treats 401 as healthy).

## Security (hardened)

- **No host port publishes.** Removed `caddy` `80:80`/`443:443`; the only public-IP
  listener remains `sshd`. Ingress is exclusively cloudflared (outbound token tunnel)
  → `opencode-caddy:80` → `opencode:4096`.
- `no-new-privileges: true` on all three services; `cap_drop: ALL` on `opencode`
  and `cloudflared` (neither binds a privileged port).
- Token-managed tunnel only; dropped the conflicting `cloudflared/config.yml.example`
  (ingress lives in the Cloudflare dashboard).
- CI now fails fast if any required secret is empty (`OPENCODE_DOMAIN`,
  `CLOUDFLARED_TOKEN`, `OPENCODE_SERVER_PASSWORD`, `ROUTER9_GATEWAY_KEY`,
  `ROUTER9_API_KEY`, `GH_TOKEN`).
- Filled the AWS credential gap: `AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY` /
  `AWS_REGION` are now injected into `env/opencode.env`.

## Backup & restore (snapshot-style)

- New `scripts/backup.sh` with `create | list | restore`:
  - `create --keep N`: stages `./data`, replaces each SQLite DB with a
    `sqlite3 .backup` copy that passes `PRAGMA integrity_check`, archives,
    gzip-tests, writes `SHA256SUMS`, prunes to the newest N.
  - `restore <archive>`: checksum-gated, moves the current tree to
    `data.pre-restore-<ts>/` (kept), extracts, re-chowns uid 1000, restarts
    `opencode`, and prints the rollback command.
- `.github/workflows/deploy.yml`: a **pre-deploy snapshot** step runs
  `backup.sh create --keep 5` before the stack is recreated; failure aborts.
- `.gitignore`: `backups/` and `data.pre-restore-*/`.

## Verification (run before first deploy)

1. `bash -n scripts/backup.sh` — passes.
2. Compose + workflow parse clean (`docker compose config` in CI).
3. Post-deploy: `scripts/backup.sh create`, then `restore <archive>` into a scratch
   checkout to confirm round-trip.

## Outstanding (not code)

- Configure the 10–13 GitHub secrets listed in the README (`ROUTER9_*` must match
  `/opt/9router/env/*.env` on the box).
- Create the Cloudflare dashboard route `opencode.<domain>` → `http://opencode-caddy:80`
  and the matching DNS record.
