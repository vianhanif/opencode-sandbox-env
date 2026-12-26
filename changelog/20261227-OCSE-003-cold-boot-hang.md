# OCSE-003 — Fix cold-boot hang: web server before TUI

Date: 2026-12-27
Status: fixed, deployed via CI

## Symptom

After a host reboot the sandbox came back **up but not serving**: `opencode web`
had `0.0.0.0:4096` bound (`/proc/net/tcp`) yet never accepted — healthcheck
"exceeded timeout (5s)", host `curl 127.0.0.1:4096` returned `000`, public URL 530
for ~10 minutes. `docker restart opencode` fixed it instantly; normal redeploys
were unaffected, only cold boots.

## Cause

1. `entrypoint.sh` started the tmux TUI (`opencode`) **and** `opencode web`
   back-to-back. Both initialize the same `sessions/opencode/opencode.db`, so on a
   cold boot the web server could bind the port before finishing init and then stall.
2. The TUI spawns `xdg-open` to show the UI; the image has no `xdg-utils`, so it
   crashed with `ENOENT` on every start — extra churn on the same startup path.

## Fix

- `scripts/entrypoint.sh`: start `opencode web` in the background, poll
  `http://127.0.0.1:4096/` until it answers (`200`/`401`, up to 120 s), **then**
  create the `firstmate` tmux session. The web server stays PID 1's child and is
  `wait`ed on, with `TERM`/`INT` forwarded so `docker stop` stays clean. If web
  exits during startup the entrypoint exits non-zero (restart policy applies).
- `Dockerfile`: install `xdg-utils` so the browser spawn stops throwing.
- `docker-compose.yml`: `start_period: 120s` (cold boot on 2 vCPU).

## Verify after deploy

1. `docker inspect opencode --format '{{.State.Health.Status}}'` → `healthy`.
2. `curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:4096/` → `401`.
3. Reboot test: `sudo reboot`, then health must reach `healthy` with no manual
   `docker restart`; logs should show `opencode web is answering on :4096` **before**
   the tmux session line.
