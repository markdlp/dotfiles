# ==============================================================================
# housekeep_common.zsh
# Shared helpers for launcher auditing, cleanup, and NixOS housekeeping scripts.
# Sourced by audit_launcher.zsh, clean_launcher.zsh, and housekeep_system.zsh.
# ==============================================================================

if [[ -t 1 ]]; then
  HK_BLUE=$'\033[1;34m'
  HK_CYAN=$'\033[1;36m'
  HK_GREEN=$'\033[1;32m'
  HK_YELLOW=$'\033[1;33m'
  HK_RED=$'\033[1;31m'
  HK_DIM=$'\033[2m'
  HK_RESET=$'\033[0m'
else
  HK_BLUE=""
  HK_CYAN=""
  HK_GREEN=""
  HK_YELLOW=""
  HK_RED=""
  HK_DIM=""
  HK_RESET=""
fi

# System Flatpaks declared in nix/aspects/desktop/apps.nix
typeset -ga HK_DECLARED_SYSTEM_FLATPAKS=(
  "io.github.nelson_lang.Nelson"
  "org.scilab.Scilab"
)

hk_section() {
  print -r -- ""
  print -r -- "${HK_BLUE}==> $1${HK_RESET}"
}

hk_info() {
  print -r -- "${HK_CYAN}[INFO]${HK_RESET} $*"
}

hk_ok() {
  print -r -- "${HK_GREEN}[OK]${HK_RESET}   $*"
}

hk_warn() {
  print -r -- "${HK_YELLOW}[WARN]${HK_RESET} $*"
}

hk_err() {
  print -r -- "${HK_RED}[ERR]${HK_RESET}  $*" >&2
}

hk_trim() {
  local s="$1"
  s="${s#"${s%%[^[:space:]]*}"}"
  s="${s%"${s##*[^[:space:]]}"}"
  print -r -- "$s"
}

hk_confirm() {
  local prompt="$1"
  local default="${2:-n}"
  local suffix="[y/N]"
  [[ "${default:l}" == "y" ]] && suffix="[Y/n]"

  local reply=""
  printf "%s %s " "$prompt" "$suffix"
  IFS= read -r reply || reply=""
  reply="${reply:-$default}"
  [[ "${reply:l}" == "y" || "${reply:l}" == "yes" ]]
}

hk_init_xdg_paths() {
  local current_user="${USER:-$(id -un)}"
  HK_DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
  HK_DATA_HOME="${HK_DATA_HOME%/}"
  HK_CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
  HK_CONFIG_HOME="${HK_CONFIG_HOME%/}"
  HK_STATE_HOME="${XDG_STATE_HOME:-$HOME/.local/state}"
  HK_STATE_HOME="${HK_STATE_HOME%/}"
  HK_USER_APP_DIR="${HK_DATA_HOME}/applications"
  HK_USER_AUTOSTART_DIR="${HK_CONFIG_HOME}/autostart"

  typeset -ga HK_SYSTEM_APP_DIRS=()
  typeset -A seen_dirs=()
  seen_dirs["$HK_USER_APP_DIR"]=1

  typeset -a candidates=()
  if [[ -n "${XDG_DATA_DIRS:-}" ]]; then
    local d
    for d in ${(s.:.)XDG_DATA_DIRS}; do
      [[ -n "$d" ]] && candidates+=("${d%/}/applications")
    done
  fi

  # Include standard NixOS & Flatpak locations even when invoked from a minimal shell/SSH
  candidates+=(
    "$HOME/.nix-profile/share/applications"
    "${HK_STATE_HOME}/nix/profiles/profile/share/applications"
    "${HK_DATA_HOME}/flatpak/exports/share/applications"
    "/var/lib/flatpak/exports/share/applications"
    "/etc/profiles/per-user/${current_user}/share/applications"
    "/run/current-system/sw/share/applications"
  )

  local c
  for c in "${candidates[@]}"; do
    [[ -d "$c" ]] || continue
    if [[ -z "${seen_dirs[$c]:-}" ]]; then
      seen_dirs["$c"]=1
      HK_SYSTEM_APP_DIRS+=("$c")
    fi
  done
}

# Parses [Desktop Entry] fields of a .desktop file without subshells or external tools.
# Sets: DE_TYPE, DE_NAME, DE_EXEC, DE_TRYEXEC, DE_ICON, DE_NODISPLAY, DE_HIDDEN, DE_IS_DANGLING_LINK
hk_parse_desktop_entry() {
  local file="$1"
  DE_TYPE=""
  DE_NAME=""
  DE_EXEC=""
  DE_TRYEXEC=""
  DE_ICON=""
  DE_NODISPLAY="false"
  DE_HIDDEN="false"
  DE_IS_DANGLING_LINK=0

  if [[ -L "$file" && ! -e "$file" ]]; then
    DE_IS_DANGLING_LINK=1
    return 0
  fi
  [[ -r "$file" ]] || return 1

  local in_entry=0
  local line key val
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line%$'\r'}"
    line="${line%"${line##*[^[:space:]]}"}"
    [[ -z "$line" || "$line" == \#* ]] && continue

    if [[ "$line" == \[*\] ]]; then
      if [[ "$line" == "[Desktop Entry]" ]]; then
        in_entry=1
        continue
      elif (( in_entry )); then
        break
      else
        continue
      fi
    fi

    (( in_entry )) || continue
    [[ "$line" == *=* ]] || continue

    key="${line%%=*}"
    val="${line#*=}"
    key="${key//[[:space:]]/}"

    case "$key" in
      Type)      DE_TYPE="$val" ;;
      Name)      DE_NAME="$val" ;;
      Exec)      DE_EXEC="$val" ;;
      TryExec)   DE_TRYEXEC="$val" ;;
      Icon)      DE_ICON="$val" ;;
      NoDisplay) DE_NODISPLAY="${val:l}" ;;
      Hidden)    DE_HIDDEN="${val:l}" ;;
    esac
  done < "$file"
  return 0
}

hk_check_bin() {
  local bin="$1"
  [[ -n "$bin" ]] || return 1
  if [[ "$bin" == */* ]]; then
    [[ -x "$bin" ]]
  else
    whence -p -- "$bin" >/dev/null 2>&1
  fi
}

# Resolves Exec= command (handling env/VAR=val prefixes and `flatpak run <app-id>`).
# Sets: EXEC_BIN, EXEC_STATUS (OK | NO_EXEC | BROKEN | BROKEN_FLATPAK), EXEC_DETAIL
hk_resolve_exec() {
  local exec_line="$1"
  EXEC_BIN=""
  EXEC_STATUS="OK"
  EXEC_DETAIL=""

  if [[ -z "$exec_line" ]]; then
    EXEC_STATUS="NO_EXEC"
    EXEC_DETAIL="empty Exec= line"
    return 0
  fi

  typeset -a words
  words=(${(z)exec_line})
  local idx=1
  local nwords=${#words}
  local w=""

  while (( idx <= nwords )); do
    w="${(Q)words[idx]}"
    if [[ "$w" == "env" || "$w" == */env ]]; then
      idx=$(( idx + 1 ))
      while (( idx <= nwords )) && [[ "${(Q)words[idx]}" == -* ]]; do
        local flag="${(Q)words[idx]}"
        idx=$(( idx + 1 ))
        if [[ "$flag" == "-u" || "$flag" == "-C" || "$flag" == "--unset" ]]; then
          idx=$(( idx + 1 ))
        fi
      done
      continue
    fi
    if [[ "$w" == [A-Za-z_][A-Za-z0-9_]*=* ]]; then
      idx=$(( idx + 1 ))
      continue
    fi
    EXEC_BIN="$w"
    break
  done

  if [[ -z "$EXEC_BIN" ]]; then
    EXEC_STATUS="NO_EXEC"
    EXEC_DETAIL="no command found in Exec="
    return 0
  fi

  if ! hk_check_bin "$EXEC_BIN"; then
    EXEC_STATUS="BROKEN"
    EXEC_DETAIL="missing executable: $EXEC_BIN"
    return 0
  fi

  if [[ "${EXEC_BIN:t}" == "flatpak" ]]; then
    local next_idx=$(( idx + 1 ))
    if (( next_idx <= nwords )) && [[ "${(Q)words[next_idx]}" == "run" ]]; then
      local scan=$(( next_idx + 1 ))
      local app_id=""
      while (( scan <= nwords )); do
        local arg="${(Q)words[scan]}"
        if [[ "$arg" == --* ]]; then
          if [[ "$arg" != *=* && ( "$arg" == "--branch" || "$arg" == "--arch" || "$arg" == "--command" ) ]]; then
            scan=$(( scan + 1 ))
          fi
          scan=$(( scan + 1 ))
          continue
        elif [[ "$arg" == -* || "$arg" == @@* || "$arg" == %* ]]; then
          scan=$(( scan + 1 ))
          continue
        else
          app_id="$arg"
          break
        fi
      done

      if [[ -n "$app_id" ]] && whence -p -- flatpak >/dev/null 2>&1; then
        if ! flatpak info "$app_id" >/dev/null 2>&1; then
          EXEC_STATUS="BROKEN_FLATPAK"
          EXEC_DETAIL="flatpak app not installed: $app_id"
          return 0
        fi
      fi
    fi
  fi

  return 0
}

# Builds desktop ID maps across system/Nix/Flatpak and user application directories.
# Sets:
#   HK_SYSTEM_DESKTOP_MAP[id] -> highest-priority non-user .desktop path
#   HK_ALL_DESKTOP_MAP[id]    -> highest-priority active .desktop path (for favorite-apps checks)
hk_build_desktop_index() {
  typeset -gA HK_SYSTEM_DESKTOP_MAP=()
  typeset -gA HK_ALL_DESKTOP_MAP=()
  typeset -A user_hidden_ids=()

  local dir f rel id

  if [[ -d "$HK_USER_APP_DIR" ]]; then
    for f in "$HK_USER_APP_DIR"/**/*.desktop(N); do
      [[ -f "$f" || -L "$f" ]] || continue
      hk_parse_desktop_entry "$f" || continue
      (( DE_IS_DANGLING_LINK )) && continue
      rel="${f#$HK_USER_APP_DIR/}"
      id="${rel//\//-}"
      if [[ "$DE_HIDDEN" == "true" ]]; then
        user_hidden_ids["$id"]=1
        continue
      fi
      [[ -n "${HK_ALL_DESKTOP_MAP[$id]:-}" ]] || HK_ALL_DESKTOP_MAP["$id"]="$f"
    done
  fi

  for dir in "${HK_SYSTEM_APP_DIRS[@]}"; do
    for f in "$dir"/**/*.desktop(N); do
      [[ -f "$f" || -L "$f" ]] || continue
      hk_parse_desktop_entry "$f" || continue
      (( DE_IS_DANGLING_LINK )) && continue
      rel="${f#$dir/}"
      id="${rel//\//-}"
      [[ -n "${HK_SYSTEM_DESKTOP_MAP[$id]:-}" ]] || HK_SYSTEM_DESKTOP_MAP["$id"]="$f"
      if [[ "$DE_HIDDEN" != "true" && -z "${user_hidden_ids[$id]:-}" ]]; then
        [[ -n "${HK_ALL_DESKTOP_MAP[$id]:-}" ]] || HK_ALL_DESKTOP_MAP["$id"]="$f"
      fi
    done
  done
}

# Evaluates a user-local .desktop file.
# Sets: ENTRY_STATE, ENTRY_REASON, ENTRY_ID
# ENTRY_STATE in: BROKEN_SYMLINK | BROKEN | BROKEN_FLATPAK | TRYEXEC_MISSING | NO_EXEC | INTENTIONAL_HIDE | SHADOWS | OK
hk_classify_user_desktop() {
  local file="$1"
  local base_dir="$2"
  local rel="${file#$base_dir/}"
  ENTRY_ID="${rel//\//-}"
  ENTRY_STATE="OK"
  ENTRY_REASON=""

  if ! hk_parse_desktop_entry "$file"; then
    ENTRY_STATE="BROKEN"
    ENTRY_REASON="unreadable file"
    return 0
  fi

  if (( DE_IS_DANGLING_LINK )); then
    ENTRY_STATE="BROKEN_SYMLINK"
    ENTRY_REASON="dangling symlink -> $(readlink "$file" 2>/dev/null || print -r -- '?')"
    return 0
  fi

  # Intentional per-user override hiding a system/Nix/Flatpak desktop entry
  if [[ "$DE_HIDDEN" == "true" || "$DE_NODISPLAY" == "true" ]]; then
    if [[ "$base_dir" == "$HK_USER_APP_DIR" && -n "${HK_SYSTEM_DESKTOP_MAP[$ENTRY_ID]:-}" ]]; then
      ENTRY_STATE="INTENTIONAL_HIDE"
      ENTRY_REASON="hides ${HK_SYSTEM_DESKTOP_MAP[$ENTRY_ID]}"
      return 0
    fi
  fi

  if [[ -n "$DE_TRYEXEC" ]] && ! hk_check_bin "$DE_TRYEXEC"; then
    ENTRY_STATE="TRYEXEC_MISSING"
    ENTRY_REASON="TryExec target missing: $DE_TRYEXEC"
    return 0
  fi

  if [[ -z "$DE_TYPE" || "$DE_TYPE" == "Application" || -n "$DE_EXEC" ]]; then
    hk_resolve_exec "$DE_EXEC"
    case "$EXEC_STATUS" in
      BROKEN|BROKEN_FLATPAK|NO_EXEC)
        ENTRY_STATE="$EXEC_STATUS"
        ENTRY_REASON="$EXEC_DETAIL"
        return 0
        ;;
    esac
  fi

  if [[ "$base_dir" == "$HK_USER_APP_DIR" && -n "${HK_SYSTEM_DESKTOP_MAP[$ENTRY_ID]:-}" ]]; then
    ENTRY_STATE="SHADOWS"
    ENTRY_REASON="shadows ${HK_SYSTEM_DESKTOP_MAP[$ENTRY_ID]}"
    return 0
  fi

  return 0
}

hk_is_declared_system_flatpak() {
  local app_id="$1"
  local d
  for d in "${HK_DECLARED_SYSTEM_FLATPAKS[@]}"; do
    [[ "$app_id" == "$d" ]] && return 0
  done
  return 1
}

hk_parse_gvariant_str_array() {
  local raw="$1"
  typeset -ga HK_GV_ITEMS=()
  raw="$(hk_trim "$raw")"
  if [[ -z "$raw" || "$raw" == "@as []" || "$raw" == "[]" ]]; then
    return 0
  fi
  raw="${raw#\[}"
  raw="${raw%\]}"

  typeset -a parts
  parts=(${(s:,:)raw})
  local p
  for p in "${parts[@]}"; do
    p="$(hk_trim "$p")"
    p="${p#\'}"
    p="${p%\'}"
    p="${p#\"}"
    p="${p%\"}"
    [[ -n "$p" ]] && HK_GV_ITEMS+=("$p")
  done
  return 0
}

hk_format_gvariant_str_array() {
  typeset -a items=("$@")
  if (( ${#items} == 0 )); then
    print -r -- "@as []"
    return 0
  fi

  local out="["
  local first=1
  local sq="'"
  local esc_sq="\\'"
  local item escaped
  for item in "${items[@]}"; do
    escaped="${item//$sq/$esc_sq}"
    if (( first )); then
      out+="'${escaped}'"
      first=0
    else
      out+=", '${escaped}'"
    fi
  done
  out+="]"
  print -r -- "$out"
}

# Collects dangling .desktop IDs referenced in ~/.local/share/applications/mimeapps.list and ~/.config/mimeapps.list
# Sets: HK_DANGLING_MIME_REFS (array of "file:line_no:id")
hk_find_dangling_mime_refs() {
  typeset -ga HK_DANGLING_MIME_REFS=()
  typeset -a mime_files=(
    "${HK_USER_APP_DIR}/mimeapps.list"
    "${HK_CONFIG_HOME}/mimeapps.list"
  )

  local mf line lno val part id
  for mf in "${mime_files[@]}"; do
    [[ -r "$mf" ]] || continue
    lno=0
    while IFS= read -r line || [[ -n "$line" ]]; do
      lno=$(( lno + 1 ))
      line="${line%$'\r'}"
      [[ -z "$line" || "$line" == \#* || "$line" == \[*\] ]] && continue
      [[ "$line" == *=* ]] || continue
      val="${line#*=}"
      for part in ${(s:;:)val}; do
        id="$(hk_trim "$part")"
        [[ "$id" == *.desktop ]] || continue
        if [[ -z "${HK_ALL_DESKTOP_MAP[$id]:-}" ]]; then
          HK_DANGLING_MIME_REFS+=("${mf}:${lno}:${id}")
        fi
      done
    done < "$mf"
  done
}
