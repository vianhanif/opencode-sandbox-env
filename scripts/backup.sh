#!/usr/bin/env bash
# OpenCode sandbox — snapshot-style backup of runtime state (the compose ./data tree).
#
# Why this exists: ./data holds everything the image does not (Opencode sessions,
# project workspaces, scratchpad, ssh keys). Losing it is like losing
# the VM disk, so we treat it like a cloud snapshot: verified archive, retention,
# and a restore path that refuses to guess.
#
# Usage:
#   scripts/backup.sh create [--keep N]     # make + verify + prune
#   scripts/backup.sh list                  # show archives
#   scripts/backup.sh restore <archive> [--yes]
#
# What is NOT in here: the repo itself (git), and the container image (built).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DATA="$ROOT/data"
STORE="$ROOT/backups"
KEEP=5
CONTAINER=opencode
STAGE=""
trap 'rm -rf "${STAGE:-}"' EXIT

die() { printf 'error: %s\n' "$*" >&2; exit 1; }
say() { printf '%s\n' "$*"; }

# Prefer the vps override when present so we talk to the same project/network.
compose() {
  if [[ -f "$ROOT/docker-compose.vps.yml" ]]; then
    docker compose -f "$ROOT/docker-compose.yml" -f "$ROOT/docker-compose.vps.yml" "$@"
  else
    docker compose -f "$ROOT/docker-compose.yml" "$@"
  fi
}

need() { command -v "$1" >/dev/null 2>&1 || die "missing dependency: $1"; }

# SQLite files cannot be trusted as plain byte copies while a process is writing.
# Stage the tree, then replace each DB with a consistent .backup copy and check it.
stage_databases() {
  local stage="$1" live rel
  command -v sqlite3 >/dev/null 2>&1 || { say "note: sqlite3 absent, keeping raw DB copies"; return 0; }
  while IFS= read -r live; do
    rel="${live#"$DATA"/}"
    # Only real SQLite files: a stray *.db (log, cache, empty stub) must not abort the run.
    if ! head -c 16 "$live" 2>/dev/null | grep -q 'SQLite format 3'; then
      say "  db skip (not sqlite): $rel"
      continue
    fi
    sqlite3 "$live" ".backup '$stage/$rel'" 2>/dev/null || die "sqlite backup failed: $rel"
    [[ "$(sqlite3 "$stage/$rel" 'PRAGMA integrity_check;' | head -1)" == "ok" ]] \
      || die "sqlite integrity check failed: $rel"
    say "  db ok: $rel"
  done < <(find "$DATA" -type f \( -name '*.sqlite' -o -name '*.sqlite3' -o -name '*.db' \) 2>/dev/null)
}

cmd_create() {
  need tar
  [[ -d "$DATA" ]] || die "no $DATA yet (start the stack once first)"
  [[ -n "$(find "$DATA" -type f -print -quit 2>/dev/null)" ]] || die "$DATA is empty"

  local ts archive
  STAGE="$(mktemp -d "$ROOT/.stage.XXXXXX")"

  say "staging $DATA"
  cp -a "$DATA/." "$STAGE/"
  stage_databases "$STAGE"

  mkdir -p "$STORE"
  ts="$(date -u +%Y%m%dT%H%M%SZ)"
  archive="$STORE/opencode-sandbox-$ts.tar.gz"

  say "archiving -> ${archive#"$ROOT"/}"
  tar czf "$archive" -C "$STAGE" .

  gzip -t "$archive" || die "archive is not valid gzip"
  local members
  members="$(tar tzf "$archive" | wc -l | tr -d ' ')"
  [[ "$members" -gt 0 ]] || die "archive is empty"
  ( cd "$STORE" && sha256sum "$(basename "$archive")" >> SHA256SUMS )

  say "ok: $(basename "$archive") · ${members} entries · $(du -h "$archive" | cut -f1)"

  # Retention: keep the newest $KEEP archives (mirrors the snapshot-quota idea).
  local prune
  prune=$(ls -1t "$STORE"/opencode-sandbox-*.tar.gz 2>/dev/null | tail -n +$((KEEP + 1)) || true)
  if [[ -n "$prune" ]]; then
    say "pruning (keep $KEEP):"
    while IFS= read -r f; do say "  - $(basename "$f")"; rm -f "$f"; done <<< "$prune"
    ( cd "$STORE" && ls -1 opencode-sandbox-*.tar.gz 2>/dev/null | xargs -I{} sha256sum {} > SHA256SUMS )
  fi
}

cmd_list() {
  [[ -d "$STORE" ]] || die "no backups yet"
  ls -lht "$STORE"/opencode-sandbox-*.tar.gz 2>/dev/null \
    | awk '{printf "  %s  %s  %s\n", $5, $6" "$7" "$8, $9}' || say "  (none)"
}

cmd_restore() {
  local archive="${1:-}" assume="${2:-}"
  [[ -n "$archive" ]] || die "usage: restore <archive> [--yes]"
  [[ -f "$archive" ]] || archive="$STORE/${archive##*/}"
  [[ -f "$archive" ]] || die "archive not found: $archive"

  # Refuse to restore something we cannot verify.
  if [[ -f "$STORE/SHA256SUMS" ]]; then
    local want actual
    want="$(awk -v f="$(basename "$archive")" '$2 == f { print $1 }' "$STORE/SHA256SUMS" | tail -1)"
    [[ -n "$want" ]] || die "no SHA256SUMS entry for $(basename "$archive")"
    actual="$(sha256sum "$archive" | awk '{ print $1 }')"
    [[ "$actual" == "$want" ]] || die "checksum mismatch for $(basename "$archive")"
    say "checksum ok"
  else
    say "warning: no SHA256SUMS, restoring unverified archive"
  fi
  gzip -t "$archive" || die "archive is not valid gzip"

  if [[ "$assume" != "--yes" ]]; then
    say "This will STOP $CONTAINER, move ./data aside, and replace it with:"
    say "  $(basename "$archive")"
    read -r -p "Continue? [y/N] " reply
    [[ "$reply" == "y" || "$reply" == "Y" ]] || die "aborted"
  fi

  need docker
  local backup_dir ts
  STAGE="$(mktemp -d "$ROOT/.stage.XXXXXX")"
  tar xzf "$archive" -C "$STAGE"
  [[ -d "$STAGE" ]] || die "extract produced nothing"

  ts="$(date -u +%Y%m%dT%H%M%SZ)"
  backup_dir="$ROOT/data.pre-restore-$ts"

  if docker inspect "$CONTAINER" >/dev/null 2>&1; then
    say "stopping $CONTAINER"
    compose stop "$CONTAINER"
  fi

  if [[ -d "$DATA" ]]; then
    say "moving current data -> $(basename "$backup_dir")"
    mv "$DATA" "$backup_dir"
  fi
  mkdir -p "$DATA"
  cp -a "$STAGE/." "$DATA/"

  # Container runs as uid 1000; bind mounts must be writable by it.
  if [[ "$(id -u)" == "0" ]]; then chown -R 1000:1000 "$DATA"; else say "note: not root, leaving ownership as-is"; fi

  say "starting $CONTAINER"
  compose up -d "$CONTAINER"
  say "restored from $(basename "$archive")"
  say "rollback: mv $backup_dir $DATA (after stopping the container)"
}

case "${1:-}" in
  create)
    [[ "${2:-}" == "--keep" && -n "${3:-}" ]] && KEEP="$3"
    cmd_create ;;
  list) cmd_list ;;
  restore) shift; cmd_restore "$@" ;;
  *) sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'; exit 1 ;;
esac
