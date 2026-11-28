#!/usr/bin/env zsh
# ==============================================================================
# housekeep_system.zsh
# Periodic NixOS housekeeping script: inspects disk usage, failed systemd units,
# NixOS generations, runs garbage collection / store optimization / journal
# vacuuming interactively, and optionally chains launcher cleanup.
# ==============================================================================

emulate -L zsh
set -euo pipefail

SCRIPT_DIR="${0:A:h}"
source "${SCRIPT_DIR}/lib/housekeep_common.zsh"

DRY_RUN=0
OLDER_THAN="5d"
SKIP_LAUNCHER=0

usage() {
  cat <<'EOF'
Usage: housekeep_system.zsh [-n|--dry-run] [--older-than <age>] [--skip-launcher] [-h|--help]

Runs interactive system maintenance for NixOS hosts (e.g. body).

Options:
  -n, --dry-run         Show inspection info and preview commands without mutating state
  --older-than <age>    Generation retention age for nix-collect-garbage (default: 5d)
  --skip-launcher       Do not offer launcher audit/cleanup at the end
  -h, --help            Display this help message
EOF
}

while (( $# > 0 )); do
  case "$1" in
    -n|--dry-run)
      DRY_RUN=1
      ;;
    --older-than)
      if (( $# < 2 )); then
        hk_err "--older-than requires a value (e.g. 5d)"
        exit 1
      fi
      OLDER_THAN="$2"
      shift
      ;;
    --skip-launcher)
      SKIP_LAUNCHER=1
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      hk_err "Unknown option: $1"
      usage >&2
      exit 1
      ;;
  esac
  shift
done

rehash
hk_init_xdg_paths

# 1. Disk & Filesystem Overview
hk_section "1. Disk Usage"
if whence -p duf >/dev/null 2>&1; then
  duf --only local || true
else
  df -h / /boot 2>/dev/null || df -h /
fi

# 2. Failed Systemd Units (system + user)
hk_section "2. Failed Systemd Units"
if whence -p systemctl >/dev/null 2>&1; then
  local sys_failed=""
  sys_failed="$(systemctl --failed --no-legend --no-pager 2>/dev/null || true)"
  if [[ -n "$(hk_trim "$sys_failed")" ]]; then
    hk_warn "Failed system units:"
    print -r -- "$sys_failed" | sed 's/^/  /'
  else
    hk_ok "No failed system units."
  fi

  local usr_failed=""
  usr_failed="$(systemctl --user --failed --no-legend --no-pager 2>/dev/null || true)"
  if [[ -n "$(hk_trim "$usr_failed")" ]]; then
    hk_warn "Failed user units:"
    print -r -- "$usr_failed" | sed 's/^/  /'
  else
    hk_ok "No failed user units."
  fi
fi

# 3. NixOS Generations & Garbage Collection
hk_section "3. Nix Generations & Garbage Collection (retention: $OLDER_THAN)"
if [[ -e /nix/var/nix/profiles/system ]] && whence -p nix-env >/dev/null 2>&1; then
  print -r -- "  Recent system generations:"
  sudo nix-env --list-generations --profile /nix/var/nix/profiles/system 2>/dev/null | tail -n 10 | sed 's/^/    /' || true
fi

if (( DRY_RUN )); then
  hk_info "[dry-run] Would offer: nix-collect-garbage --delete-older-than $OLDER_THAN"
  hk_info "[dry-run] Would offer: sudo nix-collect-garbage --delete-older-than $OLDER_THAN"
elif hk_confirm "Delete Nix generations older than $OLDER_THAN and run garbage collection?" "n"; then
  nix-collect-garbage --delete-older-than "$OLDER_THAN"
  sudo nix-collect-garbage --delete-older-than "$OLDER_THAN"
  hk_ok "Garbage collection complete."
fi

# 4. Nix Store Optimization
hk_section "4. Nix Store Optimization"
if whence -p nix >/dev/null 2>&1; then
  if (( DRY_RUN )); then
    hk_info "[dry-run] Would offer: nix store optimise"
  elif hk_confirm "Run 'nix store optimise' (deduplicate identical store files via hardlinks)?" "n"; then
    nix store optimise
    hk_ok "Nix store optimized."
  fi
fi

# 5. Journald Disk Usage
hk_section "5. Systemd Journal"
if whence -p journalctl >/dev/null 2>&1; then
  journalctl --disk-usage 2>/dev/null || true
  if (( DRY_RUN )); then
    hk_info "[dry-run] Would offer: sudo journalctl --vacuum-time=14d"
  elif hk_confirm "Vacuum systemd journal older than 14 days?" "n"; then
    sudo journalctl --vacuum-time=14d
    hk_ok "Journal vacuumed."
  fi
fi

# 6. User Cache & Backup Footprint
hk_section "6. User Cache & Backup Directories"
backup_base="${HK_STATE_HOME}/housekeep-backups"
if [[ -d "$backup_base" ]]; then
  du -sh "$backup_base" 2>/dev/null || true
  if (( ! DRY_RUN )) && hk_confirm "Delete old launcher backup snapshots under $backup_base?" "n"; then
    rm -rf -- "$backup_base"
    hk_ok "Removed $backup_base"
  fi
else
  hk_info "No launcher backup directory present."
fi

# 7. Optional Launcher Housekeeping
if (( ! SKIP_LAUNCHER )) && [[ -d "$HK_USER_APP_DIR" || -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ]]; then
  hk_section "7. Desktop Launcher Housekeeping"
  if (( DRY_RUN )); then
    zsh "${SCRIPT_DIR}/audit_launcher.zsh"
  else
    if hk_confirm "Run launcher audit now?" "y"; then
      zsh "${SCRIPT_DIR}/audit_launcher.zsh"
      print -r -- ""
      if hk_confirm "Run interactive launcher cleanup?" "n"; then
        zsh "${SCRIPT_DIR}/clean_launcher.zsh"
      fi
    fi
  fi
fi
