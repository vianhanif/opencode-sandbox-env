# OCSE-006 — Bump pinned agents SHA to ship the blog-writer skill

Date: 2027-01-02
Status: implemented, not deployed

## Finding

`Dockerfile` pinned `vianhanif/agents` at `5921b2ab315f0e001ad8843c98fe97a14cd917fc`
(OCSE-005). That commit predates `skills/blog-writer/SKILL.md`, which first appears on
`vianhanif/agents` `master` at `2df80f70d4df151b23916dd131bbf80e3cd35fc1`
("Merge pull request #1 from vianhanif/feat/blog-writer-skill"). Since skills are
discovered from `~/.agents/skills`, the sandbox image would boot without blog-writer.

## Change

- `Dockerfile`: `ARG AGENTS_REF=5921b2ab…` → **`2df80f70d4df151b23916dd131bbf80e3cd35fc1`**.

No other file changed. `deploy.yml` passes its own `AGENTS_REF` build arg and defaults to
the Dockerfile value, so the workflow is unchanged.

## Effect

- Rebuilt images carry `~/.agents/skills/blog-writer/SKILL.md` alongside the existing
  role skills.
- Local-only commit; deployment happens on push to `master` via `deploy.yml`.

## Verify

1. `docker exec opencode test -s /home/opencode/.agents/skills/blog-writer/SKILL.md` → ok.
2. `docker exec opencode git -C /home/opencode/.agents rev-parse HEAD` → `2df80f70d4df…`.
