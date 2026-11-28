#!/usr/bin/env zsh
# ==============================================================================
# audit_launcher.zsh
# Read-only audit of launcher entries (.desktop files, Nix profiles, Flatpaks,
# JetBrains Toolbox, Firefox PWAs, MIME associations, and GNOME dconf state).
# ==============================================================================

emulate -L zsh
set -euo pipefail

SCRIPT_DIR="${0:A:h}"
source "${SCRIPT_DIR}/lib/housekeep_common.zsh"

SHOW_ALL=0

usage() {
  cat <<'EOF'
Usage: audit_launcher.zsh [-a|--all] [-h|--help]

Audits desktop launcher entries and related user state on NixOS + GNOME.
Completely read-only: makes no changes to files, packages, or dconf.

Options:
  -a, --all    Also list all system/Nix/Flatpak .desktop entries
  -h, --help   Display this help message
EOF
}

while (( $# > 0 )); do
  case "$1" in
    -a|--all)
      SHOW_ALL=1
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

BROKEN_COUNT=0
SHADOW_COUNT=0
DANGLING_MIME_COUNT=0
IMPERATIVE_NIX_COUNT=0
UNDECLARED_FLATPAK_COUNT=0
DEAD_FAVORITE_COUNT=0

# 1. XDG Application Directories
hk_section "1. Active XDG Application Directories"
typeset -a all_dirs=("$HK_USER_APP_DIR" "${HK_SYSTEM_APP_DIRS[@]}")
for dir in "${all_dirs[@]}"; do
  if [[ -d "$dir" ]]; then
    typeset -a files=("$dir"/**/*.desktop(N))
    printf "  %-62s (%d .desktop files)\n" "$dir" "${#files}"
  else
    printf "  %-62s (absent)\n" "$dir"
  fi
done

# 2. User-Local Desktop & Autostart Entries
audit_user_dir() {
  local label="$1"
  local base_dir="$2"
  hk_section "$label ($base_dir)"

  if [[ ! -d "$base_dir" ]]; then
    hk_info "Directory does not exist."
    return 0
  fi

  typeset -a entries=("$base_dir"/**/*.desktop(N))
  if (( ${#entries} == 0 )); then
    hk_ok "No .desktop files present."
    return 0
  fi

  local has_validate=0
  whence -p desktop-file-validate >/dev/null 2>&1 && has_validate=1

  local f rel
  for f in "${entries[@]}"; do
    [[ -f "$f" || -L "$f" ]] || continue
    rel="${f#$base_dir/}"
    hk_classify_user_desktop "$f" "$base_dir"

    case "$ENTRY_STATE" in
      BROKEN_SYMLINK|BROKEN|BROKEN_FLATPAK|TRYEXEC_MISSING|NO_EXEC)
        BROKEN_COUNT=$(( BROKEN_COUNT + 1 ))
        print -r -- "  ${HK_RED}[${ENTRY_STATE}]${HK_RESET} $rel"
        print -r -- "      Name=${DE_NAME:-<none>} | Exec=${DE_EXEC:-<none>}"
        print -r -- "      Reason: $ENTRY_REASON"
        ;;
      SHADOWS)
        SHADOW_COUNT=$(( SHADOW_COUNT + 1 ))
        print -r -- "  ${HK_YELLOW}[SHADOWS]${HK_RESET} $rel"
        print -r -- "      Name=${DE_NAME:-<none>} | Exec=${DE_EXEC:-<none>}"
        print -r -- "      $ENTRY_REASON"
        ;;
      INTENTIONAL_HIDE)
        print -r -- "  ${HK_DIM}[HIDDEN_OVERRIDE]${HK_RESET} $rel (${ENTRY_REASON})"
        ;;
      OK)
        print -r -- "  ${HK_GREEN}[OK]${HK_RESET} $rel | Name=${DE_NAME:-<none>} | Exec=${DE_EXEC:-<none>}"
        ;;
    esac

    if (( has_validate && ! DE_IS_DANGLING_LINK )); then
      local v_err=""
      if ! v_err="$(desktop-file-validate "$f" 2>&1)"; then
        v_err="${v_err%$'\n'}"
        print -r -- "      ${HK_YELLOW}validate:${HK_RESET} ${v_err//$'\n'/; }"
      fi
    fi
  done
}

audit_user_dir "2. User-Local Launcher Entries" "$HK_USER_APP_DIR"
audit_user_dir "3. User Autostart Entries" "$HK_USER_AUTOSTART_DIR"

# 4. Icons & MIME Associations
hk_section "4. User Icons & MIME Associations"
for icon_dir in "${HK_DATA_HOME}/icons" "$HOME/.icons"; do
  if [[ -d "$icon_dir" ]]; then
    typeset -a icon_files=("$icon_dir"/**/*(N.))
    hk_info "$icon_dir (${#icon_files} files)"
  fi
done

if [[ -f "${HK_USER_APP_DIR}/mimeinfo.cache" ]]; then
  hk_info "MIME cache exists: ${HK_USER_APP_DIR}/mimeinfo.cache"
fi

hk_find_dangling_mime_refs
DANGLING_MIME_COUNT=${#HK_DANGLING_MIME_REFS}
if (( DANGLING_MIME_COUNT > 0 )); then
  hk_warn "Found $DANGLING_MIME_COUNT dangling .desktop reference(s) in mimeapps.list:"
  for ref in "${HK_DANGLING_MIME_REFS[@]}"; do
    print -r -- "    $ref"
  done
else
  hk_ok "No dangling .desktop references in mimeapps.list."
fi

# 5. Imperative Nix User Profiles
hk_section "5. Imperative Nix Profile Packages"
if whence -p nix >/dev/null 2>&1; then
  local np_out=""
  np_out="$(nix profile list 2>/dev/null || true)"
  if [[ -n "$(hk_trim "$np_out")" ]]; then
    IMPERATIVE_NIX_COUNT=$(( IMPERATIVE_NIX_COUNT + 1 ))
    hk_warn "'nix profile list' is non-empty:"
    print -r -- "$np_out" | sed 's/^/    /'
  else
    hk_ok "'nix profile list' is empty."
  fi
fi

if whence -p nix-env >/dev/null 2>&1; then
  local ne_out=""
  ne_out="$(nix-env -q 2>/dev/null || true)"
  if [[ -n "$(hk_trim "$ne_out")" ]]; then
    local ne_lines=(${(f)ne_out})
    IMPERATIVE_NIX_COUNT=$(( IMPERATIVE_NIX_COUNT + ${#ne_lines} ))
    hk_warn "'nix-env -q' has imperative packages:"
    print -r -- "$ne_out" | sed 's/^/    /'
  else
    hk_ok "'nix-env -q' is empty."
  fi
fi

# 6. Flatpaks (System & User)
hk_section "6. Flatpak Applications"
if whence -p flatpak >/dev/null 2>&1; then
  local sys_fp=""
  sys_fp="$(flatpak list --system --app --columns=application,name 2>/dev/null || true)"
  if [[ -n "$(hk_trim "$sys_fp")" ]]; then
    print -r -- "  System Flatpaks:"
    while IFS=$'\t' read -r app_id app_name; do
      [[ -z "$app_id" ]] && continue
      if hk_is_declared_system_flatpak "$app_id"; then
        print -r -- "    ${HK_GREEN}[DECLARED]${HK_RESET}   $app_id ($app_name)"
      else
        UNDECLARED_FLATPAK_COUNT=$(( UNDECLARED_FLATPAK_COUNT + 1 ))
        print -r -- "    ${HK_YELLOW}[UNDECLARED]${HK_RESET} $app_id ($app_name)"
      fi
    done <<< "$sys_fp"
  else
    hk_info "No system Flatpak apps installed."
  fi

  local usr_fp=""
  usr_fp="$(flatpak list --user --app --columns=application,name 2>/dev/null || true)"
  if [[ -n "$(hk_trim "$usr_fp")" ]]; then
    print -r -- "  User Flatpaks:"
    while IFS=$'\t' read -r app_id app_name; do
      [[ -z "$app_id" ]] && continue
      UNDECLARED_FLATPAK_COUNT=$(( UNDECLARED_FLATPAK_COUNT + 1 ))
      print -r -- "    ${HK_YELLOW}[USER]${HK_RESET}       $app_id ($app_name)"
    done <<< "$usr_fp"
  else
    hk_ok "No user-scoped Flatpak apps installed."
  fi
else
  hk_info "flatpak command not available."
fi

# 7. App-Specific User-Space Launchers (JetBrains Toolbox & Firefox PWAs)
hk_section "7. JetBrains Toolbox & Firefox PWAs"
if [[ -d "${HK_DATA_HOME}/JetBrains/Toolbox" ]]; then
  typeset -a jb_entries=("${HK_USER_APP_DIR}"/jetbrains-*.desktop(N))
  hk_info "JetBrains Toolbox dir present (${#jb_entries} jetbrains-*.desktop launcher(s))"
else
  hk_info "No JetBrains Toolbox data directory."
fi

if whence -p firefoxpwa >/dev/null 2>&1; then
  typeset -a pwa_entries=("${HK_USER_APP_DIR}"/FFPWA-*.desktop(N))
  hk_info "FirefoxPWA installed (${#pwa_entries} FFPWA-*.desktop launcher(s))"
  local pwa_out=""
  pwa_out="$(firefoxpwa profile list 2>/dev/null || true)"
  [[ -n "$(hk_trim "$pwa_out")" ]] && print -r -- "$pwa_out" | sed 's/^/    /'
fi

# 8. GNOME dconf State
hk_section "8. GNOME Launcher State (dconf)"
if whence -p dconf >/dev/null 2>&1; then
  local fav_raw=""
  fav_raw="$(dconf read /org/gnome/shell/favorite-apps 2>/dev/null || true)"
  if [[ -n "$(hk_trim "$fav_raw")" ]]; then
    hk_parse_gvariant_str_array "$fav_raw"
    print -r -- "  /org/gnome/shell/favorite-apps:"
    for fav in "${HK_GV_ITEMS[@]}"; do
      if [[ -n "${HK_ALL_DESKTOP_MAP[$fav]:-}" ]]; then
        print -r -- "    ${HK_GREEN}[EXISTS]${HK_RESET}  $fav -> ${HK_ALL_DESKTOP_MAP[$fav]}"
      else
        DEAD_FAVORITE_COUNT=$(( DEAD_FAVORITE_COUNT + 1 ))
        print -r -- "    ${HK_RED}[MISSING]${HK_RESET} $fav"
      fi
    done
  else
    hk_info "/org/gnome/shell/favorite-apps uses system default (not overridden)."
  fi

  local picker_raw=""
  picker_raw="$(dconf read /org/gnome/shell/app-picker-layout 2>/dev/null || true)"
  if [[ -n "$(hk_trim "$picker_raw")" && "$picker_raw" != "@aa{sv} []" && "$picker_raw" != "[]" ]]; then
    hk_info "/org/gnome/shell/app-picker-layout has custom entries (run 'dconf read /org/gnome/shell/app-picker-layout' to inspect)."
  fi

  local folders_raw=""
  folders_raw="$(dconf dump /org/gnome/desktop/app-folders/ 2>/dev/null || true)"
  if [[ -n "$(hk_trim "$folders_raw")" ]]; then
    hk_info "/org/gnome/desktop/app-folders/ has custom folders configured."
  fi
else
  hk_info "dconf command not available."
fi

# 9. Optional Full System / Nix Desktop Entry Listing
if (( SHOW_ALL )); then
  hk_section "9. All System / Nix / Flatpak .desktop Entries"
  for dir in "${HK_SYSTEM_APP_DIRS[@]}"; do
    print -r -- "  --- $dir ---"
    for f in "$dir"/**/*.desktop(N); do
      [[ -f "$f" || -L "$f" ]] || continue
      hk_parse_desktop_entry "$f" || continue
      rel="${f#$dir/}"
      printf "    %-48s | Name=%s | NoDisplay=%s\n" "$rel" "${DE_NAME:-<none>}" "${DE_NODISPLAY:-false}"
    done
  done
fi

# Summary
hk_section "Summary"
print -r -- "  Broken user/autostart .desktop entries : $BROKEN_COUNT"
print -r -- "  Shadowing user .desktop entries        : $SHADOW_COUNT"
print -r -- "  Dangling mimeapps.list references      : $DANGLING_MIME_COUNT"
print -r -- "  Imperative Nix profile items           : $IMPERATIVE_NIX_COUNT"
print -r -- "  Undeclared/user Flatpaks               : $UNDECLARED_FLATPAK_COUNT"
print -r -- "  Missing dconf favorite-apps            : $DEAD_FAVORITE_COUNT"

total_issues=$(( BROKEN_COUNT + SHADOW_COUNT + DANGLING_MIME_COUNT + IMPERATIVE_NIX_COUNT + UNDECLARED_FLATPAK_COUNT + DEAD_FAVORITE_COUNT ))
if (( total_issues > 0 )); then
  print -r -- ""
  hk_info "Run '${SCRIPT_DIR}/clean_launcher.zsh --dry-run' to preview interactive cleanup."
else
  print -r -- ""
  hk_ok "Launcher looks clean!"
fi
