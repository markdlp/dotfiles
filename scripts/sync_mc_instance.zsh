#!/usr/bin/env zsh
set -euo pipefail

zmodload -F zsh/stat +b:zstat

ATLAUNCHER_ROOT="${ATLAUNCHER_ROOT:-/run/media/mark/086C3F626C3F4A28/Users/mark/AppData/Roaming/ATLauncher}"
PRISM_ROOT="${PRISM_ROOT:-$HOME/.local/share/PrismLauncher}"
BACKUP_ROOT="${BACKUP_ROOT:-$HOME/.local/share/minecraft-sync-backups}"
WIN_INSTANCE="${WIN_INSTANCE:-}"
NIX_INSTANCE="${NIX_INSTANCE:-}"
INSTANCE_NAME="${INSTANCE_NAME:-}"
TOLERANCE="${TOLERANCE:-2}"
MAX_BACKUPS="${MAX_BACKUPS:-5}"
DRY_RUN=0

usage() {
  cat <<EOF
Usage: ${0:t} [options]

Bidirectionally syncs a Minecraft instance between Windows (ATLauncher) and
NixOS (PrismLauncher) using hybrid merge rules:
  - saves/          : per-world newest-wins (by level.dat, 2s tolerance)
  - mods/ + config/ : synced together as one unit (newest side mirrors with delete)
  - resourcepacks/, shaderpacks/: additive newest-wins merge (no deletions)
  - options.txt, servers.dat    : newest-wins file sync

Options:
  -i, --instance <name>  Explicit instance folder name on both launchers
  -n, --dry-run          Preview sync actions without modifying files or creating backups
  -h, --help             Show this help message

Environment overrides:
  ATLAUNCHER_ROOT, PRISM_ROOT, WIN_INSTANCE, NIX_INSTANCE, BACKUP_ROOT, TOLERANCE, MAX_BACKUPS
EOF
}

while (( $# > 0 )); do
  case "$1" in
    -i|--instance)
      [[ $# -ge 2 ]] || { print -u2 -- "Error: $1 requires an argument."; exit 1; }
      INSTANCE_NAME="$2"
      shift 2
      ;;
    -n|--dry-run)
      DRY_RUN=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      print -u2 -- "Error: unknown option: $1"
      usage >&2
      exit 1
      ;;
  esac
done

if ! command -v rsync >/dev/null 2>&1; then
  print -u2 -- "Error: rsync is required but not installed."
  exit 1
fi

stat_mtime() {
  local target="$1"
  local -A st
  if [[ -e "$target" ]]; then
    zstat -H st -- "$target"
    print -- "${st[mtime]}"
  else
    print -- 0
  fi
}

prism_game_dir() {
  local inst_dir="$1"
  if [[ -d "$inst_dir/.minecraft" ]]; then
    print -- "$inst_dir/.minecraft"
  elif [[ -d "$inst_dir/minecraft" ]]; then
    print -- "$inst_dir/minecraft"
  fi
}

# Compute the activity timestamp of a Minecraft game directory.
# Prefers newest saves/*/level.dat, falling back to newest tracked content file.
instance_mtime() {
  local dir="$1"
  local -a matches
  local max_ts=0 ts f

  [[ -d "$dir" ]] || { print -- 0; return; }

  matches=( "$dir"/saves/*/level.dat(N.om[1]) )
  if (( ${#matches} > 0 )); then
    stat_mtime "${matches[1]}"
    return
  fi

  for sub in saves mods config resourcepacks shaderpacks; do
    if [[ -d "$dir/$sub" ]]; then
      matches=( "$dir/$sub"/**/*(N.om[1]) )
      if (( ${#matches} > 0 )); then
        ts="$(stat_mtime "${matches[1]}")"
        if (( ts > max_ts )); then
          max_ts="$ts"
        fi
      fi
    fi
  done

  for f in options.txt servers.dat; do
    if [[ -f "$dir/$f" ]]; then
      ts="$(stat_mtime "$dir/$f")"
      if (( ts > max_ts )); then
        max_ts="$ts"
      fi
    fi
  done

  if (( max_ts == 0 )); then
    matches=( "$dir"/**/*(N.om[1]) )
    if (( ${#matches} > 0 )); then
      max_ts="$(stat_mtime "${matches[1]}")"
    fi
  fi

  print -- "$max_ts"
}

world_mtime() {
  local dir="$1"
  local -a matches
  local m

  [[ -d "$dir" ]] || { print -- 0; return; }

  if [[ -f "$dir/level.dat" ]]; then
    stat_mtime "$dir/level.dat"
    return
  fi

  matches=( "$dir"/**/*(N.om) )
  for m in "${matches[@]}"; do
    if [[ "${m:t}" == session.lock || "$m" == *.tmp ]]; then continue; fi
    stat_mtime "$m"
    return
  done

  print -- 0
}

# Max mtime across files AND directories in the given roots so deletions are also detected.
tree_max_mtime() {
  local max_ts=0 ts p f d
  local -a files dirs

  for p in "$@"; do
    if [[ ! -d "$p" ]]; then continue; fi

    ts="$(stat_mtime "$p")"
    if (( ts > max_ts )); then max_ts="$ts"; fi

    files=( "$p"/**/*(N.) )
    for f in "${files[@]}"; do
      if [[ "$f" == *.tmp || "$f" == */cache/* || "$f" == */cache ]]; then continue; fi
      ts="$(stat_mtime "$f")"
      if (( ts > max_ts )); then max_ts="$ts"; fi
    done

    dirs=( "$p"/**/*(N/) )
    for d in "${dirs[@]}"; do
      if [[ "$d" == */cache/* || "$d" == */cache ]]; then continue; fi
      ts="$(stat_mtime "$d")"
      if (( ts > max_ts )); then max_ts="$ts"; fi
    done
  done

  print -- "$max_ts"
}

# Discover instances: populates associative array out_map[name]=game_dir
discover_atlauncher_instances() {
  local root="$1/instances"
  local d name
  typeset -gA WIN_INSTANCES
  WIN_INSTANCES=()

  [[ -d "$root" ]] || return 1
  for d in "$root"/*(N/); do
    name="${d:t}"
    if [[ "$name" == .* || "$name" == _MMC_TEMP ]]; then continue; fi
    if [[ -f "$d/instance.json" || -d "$d/saves" || -d "$d/mods" || -d "$d/config" ]]; then
      WIN_INSTANCES[$name]="$d"
    fi
  done
}

discover_prism_instances() {
  local root="$1/instances"
  local d name gdir
  typeset -gA NIX_INSTANCES
  NIX_INSTANCES=()

  [[ -d "$root" ]] || return 1
  for d in "$root"/*(N/); do
    name="${d:t}"
    if [[ "$name" == .* || "$name" == _MMC_TEMP ]]; then continue; fi
    gdir="$(prism_game_dir "$d")"
    if [[ -n "$gdir" ]]; then
      NIX_INSTANCES[$name]="$gdir"
    fi
  done
}

# Resolve WIN_INSTANCE and NIX_INSTANCE
WIN_LABEL=""
NIX_LABEL=""

if [[ -n "$WIN_INSTANCE" && -n "$NIX_INSTANCE" ]]; then
  WIN_LABEL="${WIN_INSTANCE:t}"
  NIX_LABEL="${NIX_INSTANCE:h:t}"
else
  if [[ ! -d "$ATLAUNCHER_ROOT/instances" ]]; then
    print -u2 -- "Error: ATLauncher instances directory not found at: $ATLAUNCHER_ROOT/instances"
    print -u2 -- "Make sure the Windows drive is mounted (e.g. /run/media/mark/086C3F626C3F4A28)."
    exit 1
  fi
  if [[ ! -d "$PRISM_ROOT/instances" ]]; then
    print -u2 -- "Error: PrismLauncher instances directory not found at: $PRISM_ROOT/instances"
    exit 1
  fi

  discover_atlauncher_instances "$ATLAUNCHER_ROOT"
  discover_prism_instances "$PRISM_ROOT"

  if (( ${#WIN_INSTANCES} == 0 )); then
    print -u2 -- "Error: No ATLauncher instances found in $ATLAUNCHER_ROOT/instances"
    exit 1
  fi
  if (( ${#NIX_INSTANCES} == 0 )); then
    print -u2 -- "Error: No PrismLauncher instances found in $PRISM_ROOT/instances"
    exit 1
  fi

  if [[ -n "$INSTANCE_NAME" ]]; then
    if [[ -z "${WIN_INSTANCES[$INSTANCE_NAME]:-}" ]]; then
      print -u2 -- "Error: Instance '$INSTANCE_NAME' not found in ATLauncher ($ATLAUNCHER_ROOT/instances)."
      exit 1
    fi
    if [[ -z "${NIX_INSTANCES[$INSTANCE_NAME]:-}" ]]; then
      print -u2 -- "Error: Instance '$INSTANCE_NAME' not found in PrismLauncher ($PRISM_ROOT/instances)."
      exit 1
    fi
    WIN_LABEL="$INSTANCE_NAME"
    NIX_LABEL="$INSTANCE_NAME"
    WIN_INSTANCE="${WIN_INSTANCES[$INSTANCE_NAME]}"
    NIX_INSTANCE="${NIX_INSTANCES[$INSTANCE_NAME]}"
  else
    win_best_name=""
    win_best_ts=-1
    for name in "${(@k)WIN_INSTANCES}"; do
      ts="$(instance_mtime "${WIN_INSTANCES[$name]}")"
      if (( ts > win_best_ts )); then
        win_best_ts="$ts"
        win_best_name="$name"
      fi
    done

    nix_best_name=""
    nix_best_ts=-1
    for name in "${(@k)NIX_INSTANCES}"; do
      ts="$(instance_mtime "${NIX_INSTANCES[$name]}")"
      if (( ts > nix_best_ts )); then
        nix_best_ts="$ts"
        nix_best_name="$name"
      fi
    done

    if (( win_best_ts >= nix_best_ts )); then
      WIN_LABEL="$win_best_name"
      if [[ -n "${NIX_INSTANCES[$win_best_name]:-}" ]]; then
        NIX_LABEL="$win_best_name"
      else
        NIX_LABEL="$nix_best_name"
      fi
    else
      NIX_LABEL="$nix_best_name"
      if [[ -n "${WIN_INSTANCES[$nix_best_name]:-}" ]]; then
        WIN_LABEL="$nix_best_name"
      else
        WIN_LABEL="$win_best_name"
      fi
    fi

    WIN_INSTANCE="${WIN_INSTANCES[$WIN_LABEL]}"
    NIX_INSTANCE="${NIX_INSTANCES[$NIX_LABEL]}"
  fi
fi

[[ -d "$WIN_INSTANCE" ]] || { print -u2 -- "Error: Windows instance path does not exist: $WIN_INSTANCE"; exit 1; }
[[ -d "$NIX_INSTANCE" ]] || { print -u2 -- "Error: NixOS instance path does not exist: $NIX_INSTANCE"; exit 1; }

WIN_WRITABLE=0
if [[ -w "$WIN_INSTANCE" ]]; then
  WIN_WRITABLE=1
fi

print -- "Mapped instances:"
print -- "  Windows (ATLauncher): [$WIN_LABEL] $WIN_INSTANCE"
print -- "  NixOS   (Prism)     : [$NIX_LABEL] $NIX_INSTANCE"
if (( ! WIN_WRITABLE )); then
  print -u2 -- "Warning: Windows drive is read-only; running in host-only pull mode (ATLauncher -> PrismLauncher only)."
fi
if (( DRY_RUN )); then
  print -- "Mode: DRY RUN (no files or backups will be modified)"
fi

STAMP="$(date +%Y%m%d-%H%M%S)"
SAFE_NAME="${NIX_LABEL//[^a-zA-Z0-9._-]/_}"
RUN_BACKUP_DIR="$BACKUP_ROOT/${SAFE_NAME}-${STAMP}"
BACKUP_CREATED=0

backup_path() {
  local side="$1"
  local rel="$2"
  local src="$3"

  [[ -e "$src" ]] || return 0
  if (( DRY_RUN )); then
    print -- "  [dry-run] Would back up ($side): $rel -> $RUN_BACKUP_DIR/$side/$rel"
    return 0
  fi

  local dest="$RUN_BACKUP_DIR/$side/$rel"
  mkdir -p "${dest:h}"
  cp -rp -- "$src" "$dest"
  BACKUP_CREATED=1
}

prune_backups() {
  [[ -d "$BACKUP_ROOT" ]] || return 0
  local -a all_backups
  all_backups=( "$BACKUP_ROOT"/*(N/Om) )
  if (( ${#all_backups} > MAX_BACKUPS )); then
    local old
    for old in "${(@)all_backups:$MAX_BACKUPS}"; do
      print -- "Pruning old backup: $old"
      rm -rf -- "$old"
    done
  fi
}

run_rsync() {
  local -a flags=(-av --modify-window="$TOLERANCE")
  if (( DRY_RUN )); then
    flags+=(-n)
  fi
  rsync "${flags[@]}" "$@"
}

# 1. saves/ : per-world newest-wins
print -- ""
print -- "==> [1/3] Syncing saves/ (per-world newest-wins, ${TOLERANCE}s tolerance)..."
typeset -A ALL_WORLDS
ALL_WORLDS=()
if [[ -d "$WIN_INSTANCE/saves" ]]; then
  for d in "$WIN_INSTANCE/saves"/*(N/); do
    ALL_WORLDS[${d:t}]=1
  done
fi
if [[ -d "$NIX_INSTANCE/saves" ]]; then
  for d in "$NIX_INSTANCE/saves"/*(N/); do
    ALL_WORLDS[${d:t}]=1
  done
fi

if (( ${#ALL_WORLDS} == 0 )); then
  print -- "  No worlds found in either saves/ directory."
else
  for w in "${(@ko)ALL_WORLDS}"; do
    w_win="$WIN_INSTANCE/saves/$w"
    w_nix="$NIX_INSTANCE/saves/$w"
    ts_win="$(world_mtime "$w_win")"
    ts_nix="$(world_mtime "$w_nix")"

    if [[ -d "$w_win" && ! -d "$w_nix" ]]; then
      print -- "  World '$w': copying Windows -> NixOS (new on host)"
      (( DRY_RUN )) || mkdir -p "$w_nix"
      run_rsync --exclude='session.lock' --exclude='*.tmp' "${w_win}/" "${w_nix}/"
    elif [[ -d "$w_nix" && ! -d "$w_win" ]]; then
      if (( WIN_WRITABLE )); then
        print -- "  World '$w': copying NixOS -> Windows (new on Windows)"
        (( DRY_RUN )) || mkdir -p "$w_win"
        run_rsync --exclude='session.lock' --exclude='*.tmp' "${w_nix}/" "${w_win}/"
      else
        print -- "  World '$w': skipping NixOS -> Windows (Windows drive read-only)"
      fi
    elif (( ts_win - ts_nix > TOLERANCE )); then
      print -- "  World '$w': Windows -> NixOS (win=$ts_win > nix=$ts_nix)"
      backup_path "nix" "saves/$w" "$w_nix"
      run_rsync --delete --exclude='session.lock' --exclude='*.tmp' "${w_win}/" "${w_nix}/"
    elif (( ts_nix - ts_win > TOLERANCE )); then
      if (( WIN_WRITABLE )); then
        print -- "  World '$w': NixOS -> Windows (nix=$ts_nix > win=$ts_win)"
        backup_path "win" "saves/$w" "$w_win"
        run_rsync --delete --exclude='session.lock' --exclude='*.tmp' "${w_nix}/" "${w_win}/"
      else
        print -- "  World '$w': skipping NixOS -> Windows (Windows drive read-only)"
      fi
    else
      print -- "  World '$w': in sync (win=$ts_win, nix=$ts_nix)"
    fi
  done
fi

# 2. mods/ + config/ : evaluated together as one unit, newest side mirrors with delete
print -- ""
print -- "==> [2/3] Syncing mods/ + config/ as one unit (newest-wins mirror)..."
mc_win="$(tree_max_mtime "$WIN_INSTANCE/mods" "$WIN_INSTANCE/config")"
mc_nix="$(tree_max_mtime "$NIX_INSTANCE/mods" "$NIX_INSTANCE/config")"

mirror_mods_config() {
  local src_root="$1"
  local dst_root="$2"
  local dst_side="$3"
  local sub

  for sub in mods config; do
    if [[ -d "$src_root/$sub" ]]; then
      backup_path "$dst_side" "$sub" "$dst_root/$sub"
      (( DRY_RUN )) || mkdir -p "$dst_root/$sub"
      run_rsync --delete --exclude='*.tmp' --exclude='cache/' "${src_root}/${sub}/" "${dst_root}/${sub}/"
    elif [[ -d "$dst_root/$sub" ]]; then
      backup_path "$dst_side" "$sub" "$dst_root/$sub"
      if (( DRY_RUN )); then
        print -- "  [dry-run] Would remove $dst_root/$sub (absent on source)"
      else
        rm -rf -- "$dst_root/$sub"
      fi
    fi
  done
}

if (( mc_win == 0 && mc_nix == 0 )); then
  print -- "  Neither side has mods/ or config/."
elif (( mc_win - mc_nix > TOLERANCE )); then
  print -- "  mods/ + config/: Windows -> NixOS (win=$mc_win > nix=$mc_nix)"
  mirror_mods_config "$WIN_INSTANCE" "$NIX_INSTANCE" "nix"
elif (( mc_nix - mc_win > TOLERANCE )); then
  if (( WIN_WRITABLE )); then
    print -- "  mods/ + config/: NixOS -> Windows (nix=$mc_nix > win=$mc_win)"
    mirror_mods_config "$NIX_INSTANCE" "$WIN_INSTANCE" "win"
  else
    print -- "  mods/ + config/: skipping NixOS -> Windows (Windows drive read-only)"
  fi
else
  print -- "  mods/ + config/: in sync (win=$mc_win, nix=$mc_nix)"
fi

# 3. resourcepacks/, shaderpacks/ (additive newest-wins) & options.txt, servers.dat (newest-wins)
print -- ""
print -- "==> [3/3] Syncing resourcepacks/, shaderpacks/, options.txt, servers.dat..."
for sub in resourcepacks shaderpacks; do
  if [[ -d "$WIN_INSTANCE/$sub" ]]; then
    print -- "  $sub/: merging Windows -> NixOS (newest wins, no deletes)"
    (( DRY_RUN )) || mkdir -p "$NIX_INSTANCE/$sub"
    if (( DRY_RUN )); then
      run_rsync -u --exclude='*.tmp' "${WIN_INSTANCE}/${sub}/" "${NIX_INSTANCE}/${sub}/"
    else
      run_rsync -u --backup --backup-dir="$RUN_BACKUP_DIR/nix/$sub" --exclude='*.tmp' "${WIN_INSTANCE}/${sub}/" "${NIX_INSTANCE}/${sub}/"
      if [[ -d "$RUN_BACKUP_DIR/nix/$sub" ]]; then
        BACKUP_CREATED=1
      fi
    fi
  fi

  if (( WIN_WRITABLE )) && [[ -d "$NIX_INSTANCE/$sub" ]]; then
    print -- "  $sub/: merging NixOS -> Windows (newest wins, no deletes)"
    (( DRY_RUN )) || mkdir -p "$WIN_INSTANCE/$sub"
    if (( DRY_RUN )); then
      run_rsync -u --exclude='*.tmp' "${NIX_INSTANCE}/${sub}/" "${WIN_INSTANCE}/${sub}/"
    else
      run_rsync -u --backup --backup-dir="$RUN_BACKUP_DIR/win/$sub" --exclude='*.tmp' "${NIX_INSTANCE}/${sub}/" "${WIN_INSTANCE}/${sub}/"
      if [[ -d "$RUN_BACKUP_DIR/win/$sub" ]]; then
        BACKUP_CREATED=1
      fi
    fi
  fi
done

for f in options.txt servers.dat; do
  f_win="$WIN_INSTANCE/$f"
  f_nix="$NIX_INSTANCE/$f"
  ts_win="$(stat_mtime "$f_win")"
  ts_nix="$(stat_mtime "$f_nix")"

  if [[ -f "$f_win" && ! -f "$f_nix" ]]; then
    print -- "  $f: copying Windows -> NixOS"
    run_rsync "$f_win" "$f_nix"
  elif [[ -f "$f_nix" && ! -f "$f_win" ]]; then
    if (( WIN_WRITABLE )); then
      print -- "  $f: copying NixOS -> Windows"
      run_rsync "$f_nix" "$f_win"
    else
      print -- "  $f: skipping NixOS -> Windows (Windows drive read-only)"
    fi
  elif (( ts_win - ts_nix > TOLERANCE )); then
    print -- "  $f: Windows -> NixOS (win=$ts_win > nix=$ts_nix)"
    backup_path "nix" "$f" "$f_nix"
    run_rsync "$f_win" "$f_nix"
  elif (( ts_nix - ts_win > TOLERANCE )); then
    if (( WIN_WRITABLE )); then
      print -- "  $f: NixOS -> Windows (nix=$ts_nix > win=$ts_win)"
      backup_path "win" "$f" "$f_win"
      run_rsync "$f_nix" "$f_win"
    else
      print -- "  $f: skipping NixOS -> Windows (Windows drive read-only)"
    fi
  elif (( ts_win > 0 || ts_nix > 0 )); then
    print -- "  $f: in sync (win=$ts_win, nix=$ts_nix)"
  fi
done

if (( ! DRY_RUN )); then
  prune_backups
  print -- ""
  if (( BACKUP_CREATED )); then
    print -- "Done. Backup saved at $RUN_BACKUP_DIR (keeping last $MAX_BACKUPS backups)."
  else
    print -- "Done. No existing files were overwritten, so no backup was needed."
  fi
else
  print -- ""
  print -- "Dry run complete. No files were modified."
fi
