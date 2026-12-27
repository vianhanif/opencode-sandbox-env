# OCSE-005 — Drop Firstmate, install vianhanif/agents as the rule authority

Date: 2026-12-27
Status: implemented, deployed via CI

## Finding

`/home/opencode/.firstmate` was **not a sidecar**: no daemon, no cron, no `fm-*` process
running. It was an 84 MB checkout (273 scripts) referenced in four places:

1. `Dockerfile` clone + `PATH`
2. `entrypoint.sh` copying its `AGENTS.md` (51 KB) to `~/.config/opencode/AGENTS.md`
3. tmux session `firstmate` started with `-c /home/opencode/.firstmate`
4. seeded `config/{backend,crew-harness,crew-dispatch.json,mcp.json}`

So it was optional, but it owned the global rules and the TUI working directory.

## Change

- `Dockerfile`: `ARG FIRSTMATE_REF` → **`ARG AGENTS_REF=5921b2ab…`** (pinned
  `github.com/vianhanif/agents`), cloned to `/home/opencode/.agents`. Removed the
  `.firstmate` clone, its `PATH` entry, `FM_HOME`, and the `config/` seed copy.
- `entrypoint.sh`: copies `~/.agents/AGENTS.md` → `~/.config/opencode/AGENTS.md`
  (warns if missing); tmux session renamed to `opencode` with cwd `~/projects`;
  `FM_HOME` replaced by `HOME_DIR`.
- `config/`: firstmate seeds deleted; only `opencode.json` remains (provider, MCP,
  permissions).
- `docker-compose.yml`: dropped the `./data/config` bind mount.
- `deploy.yml`: `firstmate_ref` input → `agents_ref`, resolves `vianhanif/agents`,
  passes `--build-arg AGENTS_REF`; smoke test now asserts `~/.agents/AGENTS.md` and
  `~/.config/opencode/AGENTS.md` exist instead of `crew-harness`.

Skills are discovered from `~/.agents/skills` (same mechanism the local machine uses),
so no config entry is needed.

## Effect

- Image −84 MB and −273 scripts; sessions no longer carry the 51 KB Firstmate contract,
  they carry the personal `AGENTS.md` instead.
- Operator TUI opens in `~/projects`, not in a vendor checkout.

## Verify

1. `docker exec opencode test -s /home/opencode/.config/opencode/AGENTS.md` → ok, and
   the first line matches `~/.agents/AGENTS.md` (`# AGENTS.md`).
2. `docker exec opencode tmux display-message -p -t opencode '#{pane_current_path}'`
   → `/home/opencode/projects`.
3. `docker exec opencode ls /home/opencode/.agents/skills` → planner, coder, review…
4. `docker exec opencode test -d /home/opencode/.firstmate` → absent.
