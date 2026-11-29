#!/usr/bin/env zsh
set -euo pipefail

WIN_INSTANCE="${WIN_INSTANCE:-/mnt/windows-mc/instances/MyInstance}"
NIX_INSTANCE="${NIX_INSTANCE:-$HOME/.local/share/PrismLauncher/instances/MyInstance/.minecraft}"
BACKUP_ROOT="${BACKUP_ROOT:-$HOME/.local/share/minecraft-sync-backups}"

latest_mtime() {
  local dir="$1"
  local -a matches
  local target

  [[ -d "$dir" ]] || { echo 0; return; }

  # Prefer newest level.dat across worlds; fall back to newest file in instance
  matches=( "$dir"/**/level.dat(N.om[1]) )
  if (( ${#matches} > 0 )); then
    target="${matches[1]}"
  else
    matches=( "$dir"/**/*(N.om[1]) )
    target="${matches[1]:-}"
  fi

  if [[ -n "$target" ]]; then
    zmodload -F zsh/stat +b:zstat
    local -A st
    zstat -H st -- "$target"
    print -- "${st[mtime]}"
  else
    print -- 0
  fi
}

win_ts="$(latest_mtime "$WIN_INSTANCE")"
nix_ts="$(latest_mtime "$NIX_INSTANCE")"

if (( win_ts > nix_ts )); then
  SRC="$WIN_INSTANCE"
  DST="$NIX_INSTANCE"
  DIRECTION="Windows (ATLauncher) -> NixOS (Prism)"
elif (( nix_ts > win_ts )); then
  SRC="$NIX_INSTANCE"
  DST="$WIN_INSTANCE"
  DIRECTION="NixOS (Prism) -> Windows (ATLauncher)"
else
  print -u2 -- "Instances appear in sync (mtime: $win_ts). Nothing to do."
  exit 0
fi

mkdir -p "$DST" "$BACKUP_ROOT"
STAMP="$(date +%Y%m%d-%H%M%S)"
cp -a "$DST" "$BACKUP_ROOT/instance-backup-$STAMP"

print -- "Syncing ($DIRECTION)..."
rsync -av --delete \
  --exclude='session.lock' \
  --exclude='*.tmp' \
  --exclude='logs/' \
  --exclude='crash-reports/' \
  --exclude='cache/' \
  --exclude='webcache/' \
  --exclude='instance.json' \
  --exclude='mmc-pack.json' \
  --exclude='options.txt' \
  "${SRC%/}/" "${DST%/}/"

print -- "Done. Backup saved at $BACKUP_ROOT/instance-backup-$STAMP"