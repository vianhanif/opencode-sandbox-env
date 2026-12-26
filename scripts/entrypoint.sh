#!/bin/bash
set -euo pipefail

FM_HOME="${FM_HOME:-/home/opencode}"
SEED_DIR=/opt/opencode-seed

# Seed directories on first boot (volumes may be empty)
for dir in projects data state config scratchpad sessions; do
    mkdir -p "$FM_HOME/$dir"
done

# Workspace dirs the web UI offers must exist, otherwise prompt_async fails
# with "FileSystem.realPath ... ENOENT" and chat never responds.
mkdir -p "$FM_HOME/projects" "$FM_HOME/work" "$FM_HOME/personal"

# Ensure .ssh exists (even if volume not mounted); tolerate read-only mounts
mkdir -p "$FM_HOME/.ssh" 2>/dev/null || true
if [ -w "$FM_HOME/.ssh" ]; then
    chmod 700 "$FM_HOME/.ssh"
fi

# Seed firstmate config on first boot — only if missing so later manual edits win
if [[ -d "$SEED_DIR" ]]; then
    mkdir -p "$FM_HOME/config"
    for f in backend crew-harness crew-dispatch.json mcp.json; do
        [[ -e "$FM_HOME/config/$f" ]] || cp "$SEED_DIR/$f" "$FM_HOME/config/$f" 2>/dev/null || true
    done
fi

# tmux needs TERM even in non-tty containers
# ponytail: bind-mount host dirs must be owned by uid 1000 (chown on host before up)
export TERM=xterm-256color

# Make firstmate's AGENTS.md the global OpenCode rules so every session
# (web + TUI) sees them regardless of working directory.
if [[ -f "$FM_HOME/.firstmate/AGENTS.md" ]]; then
    mkdir -p "$FM_HOME/.config/opencode"
    cp "$FM_HOME/.firstmate/AGENTS.md" "$FM_HOME/.config/opencode/AGENTS.md"
fi

# Start the V2 API + web server FIRST, and only launch the TUI once it answers.
# Cold-boot race: the TUI client and the server both initialize the same
# sessions/opencode/opencode.db. Starting them together left the server bound to
# :4096 but not accepting (container unhealthy after a host reboot). One starts, then the other.
# V2 command is `serve` (V1's `web` was removed); V1->V2 server API is a breaking change.
opencode serve --hostname 0.0.0.0 --port 4096 &
WEB_PID=$!

# Forward signals so `docker stop` stays clean.
trap 'kill -TERM "$WEB_PID" 2>/dev/null || true' TERM INT

ready=""
for _ in $(seq 1 60); do
    code="$(curl -s -o /dev/null -m 2 -w '%{http_code}' http://127.0.0.1:4096/ 2>/dev/null || true)"
    if [ "$code" = "200" ] || [ "$code" = "401" ]; then
        ready=1
        break
    fi
    kill -0 "$WEB_PID" 2>/dev/null || { echo "opencode serve exited during startup" >&2; exit 1; }
    sleep 2
done
if [ -n "$ready" ]; then
    echo "opencode serve is answering on :4096"
else
    echo "WARN: opencode serve not answering after 120s; continuing" >&2
fi

# Create tmux session 'firstmate' if not exists.
# The TUI attaches to the same server with --server instead of spawning its own.
if ! tmux has-session -t firstmate 2>/dev/null; then
    tmux new-session -d -s firstmate -c "$FM_HOME/.firstmate"
    tmux send-keys -t firstmate 'opencode --server http://127.0.0.1:4096' Enter
fi

# Keep the server as the container's main process.
# Password auth via OPENCODE_PASSWORD (V2) / OPENCODE_SERVER_PASSWORD (still read by V2).
wait "$WEB_PID"
