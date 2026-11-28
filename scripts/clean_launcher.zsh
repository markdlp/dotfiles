#!/usr/bin/env zsh
# ==============================================================================
# clean_launcher.zsh
# Interactive housekeeping script for removing obsolete launcher remnants,
# shadowing .desktop files, imperative Nix/Flatpak leftovers, and dead GNOME
# favorite-apps entries, then refreshing desktop & icon caches.
# ==============================================================================

emulate -L zsh
set -euo pipefail

SCRIPT_DIR="${0:A:h}"
source "${SCRIPT_DIR}/lib/housekeep_common.zsh"

DRY_RUN=0
PURGE=0

usage() {
  cat <<'EOF'
Usage: clean_launcher.zsh [-n|--dry-run] [--purge] [-h|--help]

Interactively cleans obsolete launcher remnants on NixOS + GNOME.
By default, removed files are moved to a timestamped backup directory under
~/.local/state/housekeep-backups/ rather than permanently deleted.

Options:
  -n, --dry-run   Preview proposed actions without modifying anything
  --purge         Delete files instead of moving them to backup storage
  -h, --help      Display this help message
EOF
}

while (( $# > 0 )); do
  case "$1" in
    -n|--dry-run)
      DRY_RUN=1
      ;;
    --purge)
      PURGE=1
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
hk_build_desktop_index

BACKUP_ROOT="${HK_STATE_HOME}/housekeep-backups/$(date +%Y%m%d_%H%M%S)"
BACKUP_USED=0

remove_or_backup_file() {
  local file="$1"
  local rel_label="$2"

  if (( DRY_RUN )); then
    if (( PURGE )); then
      hk_info "[dry-run] Would delete: $file"
    else
      hk_info "[dry-run] Would move to backup ($BACKUP_ROOT/$rel_label): $file"
    fi
    return 0
  fi

  if (( PURGE )); then
    rm -f -- "$file"
    hk_ok "Deleted: $file"
  else
    local dest="${BACKUP_ROOT}/${rel_label}"
    mkdir -p -- "${dest:h}"
    mv -- "$file" "$dest"
    BACKUP_USED=1
    hk_ok "Backed up -> $dest"
  fi
}

# 1. Clean broken and shadowing user .desktop / autostart files
clean_desktop_dir() {
  local label="$1"
  local base_dir="$2"
  local rel_prefix="$3"

  hk_section "$label ($base_dir)"
  if [[ ! -d "$base_dir" ]]; then
    hk_info "Directory does not exist; skipping."
    return 0
  fi

  typeset -a broken_files=()
  typeset -a broken_reasons=()
  typeset -a shadow_files=()
  typeset -a shadow_reasons=()

  local f
  for f in "$base_dir"/**/*.desktop(N); do
    [[ -f "$f" || -L "$f" ]] || continue
    hk_classify_user_desktop "$f" "$base_dir"
    case "$ENTRY_STATE" in
      BROKEN_SYMLINK|BROKEN|BROKEN_FLATPAK|TRYEXEC_MISSING|NO_EXEC)
        broken_files+=("$f")
        broken_reasons+=("[${ENTRY_STATE}] Name=${DE_NAME:-<none>} | $ENTRY_REASON")
        ;;
      SHADOWS)
        shadow_files+=("$f")
        shadow_reasons+=("Name=${DE_NAME:-<none>} | $ENTRY_REASON")
        ;;
    esac
  done

  if (( ${#broken_files} == 0 )); then
    hk_ok "No broken entries found."
  else
    hk_warn "Found ${#broken_files} broken entry/entries:"
    local i=1
    local apply_all=0
    local stop_broken=0
    while (( i <= ${#broken_files} )); do
      local file="${broken_files[i]}"
      local reason="${broken_reasons[i]}"
      local rel="${rel_prefix}/${file#$base_dir/}"
      print -r -- "  - $file"
      print -r -- "    $reason"

      if (( DRY_RUN )); then
        remove_or_backup_file "$file" "$rel"
      elif (( apply_all )); then
        remove_or_backup_file "$file" "$rel"
      elif (( ! stop_broken )); then
        local ans=""
        printf "    Remove this broken entry? [y]es / [n]o / [a]ll broken / [q]uit section [y/n/a/q] "
        IFS= read -r ans || ans="n"
        case "${ans:l}" in
          y|yes)
            remove_or_backup_file "$file" "$rel"
            ;;
          a|all)
            apply_all=1
            remove_or_backup_file "$file" "$rel"
            ;;
          q|quit)
            stop_broken=1
            ;;
          *)
            hk_info "Skipped: $file"
            ;;
        esac
      fi
      i=$(( i + 1 ))
    done
  fi

  if (( ${#shadow_files} > 0 )); then
    print -r -- ""
    hk_warn "Found ${#shadow_files} user entry/entries shadowing Nix/system/Flatpak launchers:"
    local j=1
    while (( j <= ${#shadow_files} )); do
      local sfile="${shadow_files[j]}"
      local sreason="${shadow_reasons[j]}"
      local srel="${rel_prefix}/${sfile#$base_dir/}"
      print -r -- "  - $sfile"
      print -r -- "    $sreason"
      if (( DRY_RUN )); then
        remove_or_backup_file "$sfile" "$srel"
      elif hk_confirm "    Remove shadow file so the Nix/system entry is used?" "n"; then
        remove_or_backup_file "$sfile" "$srel"
      fi
      j=$(( j + 1 ))
    done
  fi
}

clean_desktop_dir "1. User Launcher Entries" "$HK_USER_APP_DIR" "applications"
clean_desktop_dir "2. User Autostart Entries" "$HK_USER_AUTOSTART_DIR" "autostart"

# Rebuild index after local .desktop removals
hk_build_desktop_index

# 3. MIME cache & dangling mimeapps.list references
hk_section "3. MIME Cache & Associations"
if [[ -f "${HK_USER_APP_DIR}/mimeinfo.cache" ]]; then
  if (( DRY_RUN )); then
    hk_info "[dry-run] Would refresh/remove stale ${HK_USER_APP_DIR}/mimeinfo.cache"
  elif hk_confirm "Remove stale ${HK_USER_APP_DIR}/mimeinfo.cache (regenerated during cache refresh)?" "y"; then
    remove_or_backup_file "${HK_USER_APP_DIR}/mimeinfo.cache" "applications/mimeinfo.cache"
  fi
fi

hk_find_dangling_mime_refs
if (( ${#HK_DANGLING_MIME_REFS} > 0 )); then
  hk_warn "Dangling .desktop references remain in mimeapps.list (review manually):"
  for ref in "${HK_DANGLING_MIME_REFS[@]}"; do
    print -r -- "  $ref"
  done
else
  hk_ok "No dangling .desktop references in mimeapps.list."
fi

# 4. Imperative Nix user packages
hk_section "4. Imperative Nix Profile Cleanup"
if whence -p nix-env >/dev/null 2>&1; then
  local ne_out=""
  ne_out="$(nix-env -q 2>/dev/null || true)"
  if [[ -n "$(hk_trim "$ne_out")" ]]; then
    typeset -a ne_pkgs=(${(f)ne_out})
    for pkg in "${ne_pkgs[@]}"; do
      [[ -z "$pkg" ]] && continue
      if (( DRY_RUN )); then
        hk_info "[dry-run] Would prompt to run: nix-env -e $pkg"
      elif hk_confirm "Uninstall imperative nix-env package '$pkg'?" "n"; then
        nix-env -e "$pkg"
      fi
    done
  else
    hk_ok "No nix-env packages installed."
  fi
fi

if whence -p nix >/dev/null 2>&1; then
  local np_out=""
  np_out="$(nix profile list 2>/dev/null || true)"
  if [[ -n "$(hk_trim "$np_out")" ]]; then
    hk_warn "Active 'nix profile' entries detected:"
    print -r -- "$np_out" | sed 's/^/  /'
    if (( ! DRY_RUN )); then
      hk_info "Enter space-separated entry name(s) or index(es) to remove (or press Enter to skip):"
      local to_remove=""
      printf "> "
      IFS= read -r to_remove || to_remove=""
      if [[ -n "$(hk_trim "$to_remove")" ]]; then
        typeset -a rm_items=(${=to_remove})
        for item in "${rm_items[@]}"; do
          nix profile remove "$item" || hk_warn "Could not remove '$item'"
        done
      fi
    fi
  else
    hk_ok "No 'nix profile' entries installed."
  fi
fi

# 5. Imperative Flatpaks & unused runtimes
hk_section "5. Flatpak Cleanup"
if whence -p flatpak >/dev/null 2>&1; then
  local sys_fp=""
  sys_fp="$(flatpak list --system --app --columns=application,name 2>/dev/null || true)"
  if [[ -n "$(hk_trim "$sys_fp")" ]]; then
    typeset -a sys_fp_lines=(${(f)sys_fp})
    local fp_line app_id app_name
    for fp_line in "${sys_fp_lines[@]}"; do
      [[ -z "$fp_line" ]] && continue
      app_id="${fp_line%%$'\t'*}"
      app_name="${fp_line#*$'\t'}"
      [[ "$app_name" == "$app_id" ]] && app_name=""
      [[ -z "$app_id" ]] && continue
      hk_is_declared_system_flatpak "$app_id" && continue
      if (( DRY_RUN )); then
        hk_info "[dry-run] Would prompt to uninstall undeclared system Flatpak: $app_id ($app_name)"
      elif hk_confirm "Uninstall undeclared system Flatpak '$app_id' ($app_name)?" "n"; then
        flatpak uninstall -y --system "$app_id"
      fi
    done
  fi

  local usr_fp=""
  usr_fp="$(flatpak list --user --app --columns=application,name 2>/dev/null || true)"
  if [[ -n "$(hk_trim "$usr_fp")" ]]; then
    typeset -a usr_fp_lines=(${(f)usr_fp})
    local fp_line app_id app_name
    for fp_line in "${usr_fp_lines[@]}"; do
      [[ -z "$fp_line" ]] && continue
      app_id="${fp_line%%$'\t'*}"
      app_name="${fp_line#*$'\t'}"
      [[ "$app_name" == "$app_id" ]] && app_name=""
      [[ -z "$app_id" ]] && continue
      if (( DRY_RUN )); then
        hk_info "[dry-run] Would prompt to uninstall user Flatpak: $app_id ($app_name)"
      elif hk_confirm "Uninstall user Flatpak '$app_id' ($app_name)?" "n"; then
        flatpak uninstall -y --user "$app_id"
      fi
    done
  fi

  if (( DRY_RUN )); then
    hk_info "[dry-run] Would prompt to run: flatpak uninstall --unused"
  elif hk_confirm "Prune unused Flatpak runtimes ('flatpak uninstall --unused')?" "y"; then
    flatpak uninstall -y --unused || true
  fi
else
  hk_info "flatpak not installed; skipping."
fi

# 6. GNOME dconf favorite-apps & app-picker-layout
hk_section "6. GNOME dconf Launcher Cleanup"
hk_build_desktop_index
if whence -p dconf >/dev/null 2>&1; then
  local fav_raw=""
  fav_raw="$(dconf read /org/gnome/shell/favorite-apps 2>/dev/null || true)"
  if [[ -n "$(hk_trim "$fav_raw")" ]]; then
    hk_parse_gvariant_str_array "$fav_raw"
    typeset -a valid_favs=()
    typeset -a dead_favs=()
    for fav in "${HK_GV_ITEMS[@]}"; do
      if [[ -n "${HK_ALL_DESKTOP_MAP[$fav]:-}" ]]; then
        valid_favs+=("$fav")
      else
        dead_favs+=("$fav")
      fi
    done

    if (( ${#dead_favs} > 0 )); then
      local cleaned_gv=""
      cleaned_gv="$(hk_format_gvariant_str_array "${valid_favs[@]}")"
      hk_warn "Found ${#dead_favs} missing favorite-apps ID(s): ${(j:, :)dead_favs}"
      print -r -- "  Proposed /org/gnome/shell/favorite-apps: $cleaned_gv"
      if (( DRY_RUN )); then
        hk_info "[dry-run] Would update /org/gnome/shell/favorite-apps via dconf write"
      elif hk_confirm "Update /org/gnome/shell/favorite-apps?" "y"; then
        dconf write /org/gnome/shell/favorite-apps "$cleaned_gv"
        hk_ok "Updated /org/gnome/shell/favorite-apps."
      fi
    else
      hk_ok "All pinned /org/gnome/shell/favorite-apps entries exist."
    fi
  fi

  local picker_raw=""
  picker_raw="$(dconf read /org/gnome/shell/app-picker-layout 2>/dev/null || true)"
  if [[ -n "$(hk_trim "$picker_raw")" && "$picker_raw" != "@aa{sv} []" && "$picker_raw" != "[]" ]]; then
    if (( DRY_RUN )); then
      hk_info "[dry-run] Would offer to reset /org/gnome/shell/app-picker-layout"
    elif hk_confirm "Reset custom /org/gnome/shell/app-picker-layout to clear stale app grid slots?" "n"; then
      dconf reset /org/gnome/shell/app-picker-layout
      hk_ok "Reset /org/gnome/shell/app-picker-layout."
    fi
  fi
fi

# 7. Rebuild Desktop & Icon Caches
hk_section "7. Refresh Desktop & Icon Caches"
if (( DRY_RUN )); then
  hk_info "[dry-run] Would run update-desktop-database and gtk-update-icon-cache (if present)."
else
  if whence -p update-desktop-database >/dev/null 2>&1 && [[ -d "$HK_USER_APP_DIR" ]]; then
    update-desktop-database "$HK_USER_APP_DIR" 2>/dev/null || true
    hk_ok "Refreshed desktop database for $HK_USER_APP_DIR"
  fi
  if whence -p gtk-update-icon-cache >/dev/null 2>&1 && [[ -d "${HK_DATA_HOME}/icons/hicolor" ]]; then
    gtk-update-icon-cache -f -t "${HK_DATA_HOME}/icons/hicolor" 2>/dev/null || true
    hk_ok "Refreshed hicolor icon cache"
  fi
fi

hk_section "Done"
if (( BACKUP_USED )); then
  hk_info "Removed files were backed up under: $BACKUP_ROOT"
fi
hk_info "If GNOME Shell still displays cached icons, log out and back in (or press Alt+F2 -> 'r' on X11)."
