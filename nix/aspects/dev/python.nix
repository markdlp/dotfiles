{ inputs, ... }:

{
  flake.modules.nixos.dev-python =
    { pkgs, lib, ... }:
    let
      pkgsUnstable = inputs.nixpkgs-unstable.legacyPackages.${pkgs.stdenv.hostPlatform.system};
      uvPkg = pkgsUnstable.uv;
      marimoPkg = pkgsUnstable.python3Packages.marimo;

      # Wrap Nix-packaged `marimo` so `--sandbox` / `--sandbox=uv` delegates to `uvx marimo`.
      # Marimo 0.25+'s sandbox server (`launch_server`) passes `--python <sys.executable>` to
      # `uv run --with marimo[lsp]`. If the outer CLI runs on Nix Python, its glibc interpreter
      # bypasses `/lib64/ld-linux-x86-64.so.2` (`nix-ld`), causing PyPI manylinux wheels such as
      # `pyzmq` to fail with `libstdc++.so.6: cannot open shared object file`. Running `--sandbox`
      # via `uvx` keeps both the server and sandbox kernels on uv-managed standalone Pythons that
      # use `nix-ld`, while non-sandbox invocations still use instant offline Nix Marimo.
      marimoCli = pkgs.writeShellScriptBin "marimo" ''
        set -euo pipefail

        wants_uvx_sandbox() {
          local use_uvx=0
          while [[ $# -gt 0 ]]; do
            case "$1" in
              --)
                break
                ;;
              --no-sandbox)
                use_uvx=0
                ;;
              --sandbox=uv)
                use_uvx=1
                ;;
              --sandbox=*)
                use_uvx=0
                ;;
              --sandbox)
                if [[ "''${2:-}" == "pixi" ]]; then
                  use_uvx=0
                  shift
                else
                  use_uvx=1
                fi
                ;;
            esac
            shift
          done
          [[ "$use_uvx" -eq 1 ]]
        }

        if wants_uvx_sandbox "$@"; then
          export UV_PYTHON_PREFERENCE="''${UV_PYTHON_PREFERENCE:-managed}"
          export UV_PYTHON_DOWNLOADS="''${UV_PYTHON_DOWNLOADS:-automatic}"
          if [[ -z "''${NIX_LD:-}" && -e /run/current-system/sw/share/nix-ld/lib/ld.so ]]; then
            export NIX_LD=/run/current-system/sw/share/nix-ld/lib/ld.so
          fi
          if [[ -z "''${NIX_LD_LIBRARY_PATH:-}" && -d /run/current-system/sw/share/nix-ld/lib ]]; then
            export NIX_LD_LIBRARY_PATH=/run/current-system/sw/share/nix-ld/lib
          fi
          exec "${uvPkg}/bin/uvx" marimo "$@"
        fi
        exec "${marimoPkg}/bin/marimo" "$@"
      '';

      mrm = pkgs.writeShellScriptBin "mrm" ''
        set -euo pipefail

        # Preserve any active devenv/virtualenv PATH entries first, while ensuring
        # core tools are available even when invoked non-interactively via `wsl -- mrm`.
        export PATH="$PATH:${
          lib.makeBinPath [
            uvPkg
            marimoCli
            pkgs.tmux
            pkgs.curl
            pkgs.iproute2
            pkgs.coreutils
            pkgs.gnused
            pkgs.gnugrep
            pkgs.procps
            pkgs.gawk
          ]
        }"

        HOST="''${MRM_HOST:-127.0.0.1}"
        PORT="''${MRM_PORT:-2718}"
        PWA_NAME="''${MRM_PWA_NAME:-Marimo}"
        PWA_APP_ID="''${MRM_PWA_APP_ID:-}"
        PWA_PROFILE="''${MRM_PWA_PROFILE:-Default}"
        TIMEOUT="''${MRM_TIMEOUT:-90}"
        SESSION="marimo"

        STATE_DIR="''${XDG_STATE_HOME:-$HOME/.local/state}/marimo-mrm"
        STATE_FILE="$STATE_DIR/session.env"
        LOG_FILE="$STATE_DIR/session.log"

        is_wsl() {
          [[ -r /proc/sys/fs/binfmt_misc/WSLInterop || -n "''${WSL_DISTRO_NAME:-}" ]]
        }

        get_listener_pid() {
          ss -ltnp "sport = :$PORT" 2>/dev/null \
            | sed -n 's/.*pid=\([0-9][0-9]*\).*/\1/p' \
            | head -n 1
        }

        get_proc_name() {
          local pid="$1"
          ps -p "$pid" -o comm= 2>/dev/null | tr -d '[:space:]' || true
        }

        extract_token_line() {
          [[ -f "$LOG_FILE" ]] || return 1
          sed -r 's/\x1B\[[0-9;?]*[ -/]*[@-~]//g' "$LOG_FILE" \
            | grep -Eo 'https?://[^[:space:]]+\?access_token=[^][:space:]"'"'"')]+' \
            | tail -n 1
        }

        copy_clipboard() {
          local value="$1"
          if is_wsl; then
            local clip_exe="/mnt/c/Windows/System32/clip.exe"
            if [[ -x "$clip_exe" ]]; then
              printf '%s' "$value" | "$clip_exe"
              return 0
            elif command -v clip.exe >/dev/null 2>&1; then
              printf '%s' "$value" | clip.exe
              return 0
            fi
          fi
          if command -v wl-copy >/dev/null 2>&1 && [[ -n "''${WAYLAND_DISPLAY:-}" ]]; then
            printf '%s' "$value" | wl-copy
            return 0
          elif command -v xclip >/dev/null 2>&1 && [[ -n "''${DISPLAY:-}" ]]; then
            printf '%s' "$value" | xclip -selection clipboard
            return 0
          fi
          return 1
        }

        open_ui() {
          local url="http://''${HOST}:''${PORT}"
          if is_wsl; then
            local edge_proxy="/mnt/c/Program Files (x86)/Microsoft/Edge/Application/msedge_proxy.exe"
            local edge_exe="/mnt/c/Program Files (x86)/Microsoft/Edge/Application/msedge.exe"
            if [[ ! -x "$edge_proxy" ]]; then
              edge_proxy="/mnt/c/Program Files/Microsoft/Edge/Application/msedge_proxy.exe"
            fi
            if [[ ! -x "$edge_exe" ]]; then
              edge_exe="/mnt/c/Program Files/Microsoft/Edge/Application/msedge.exe"
            fi

            if [[ -n "$PWA_APP_ID" && -x "$edge_proxy" ]]; then
              echo "Opening Edge PWA (app-id=$PWA_APP_ID, profile=$PWA_PROFILE)..."
              nohup "$edge_proxy" "--profile-directory=$PWA_PROFILE" "--app-id=$PWA_APP_ID" >/dev/null 2>&1 &
              return 0
            fi

            local ps_exe="/mnt/c/Windows/System32/WindowsPowerShell/v1.0/powershell.exe"
            if [[ -x "$ps_exe" ]]; then
              # Fast shortcut discovery: Start Menu (-Depth 2) and Desktop (top-level only)
              WSLENV="MRM_LOOKUP_PWA:MRM_LOOKUP_URL''${WSLENV:+:$WSLENV}" \
                MRM_LOOKUP_PWA="$PWA_NAME" \
                MRM_LOOKUP_URL="$url" \
                "$ps_exe" -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command - <<'PS_EOF'
$pwaName = $env:MRM_LOOKUP_PWA
$url = $env:MRM_LOOKUP_URL
$startRoots = @(
  (Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs'),
  (Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs')
) | Where-Object { $_ -and (Test-Path -LiteralPath $_ -ErrorAction SilentlyContinue) } | Select-Object -Unique
$deskRoots = @(
  [Environment]::GetFolderPath('Desktop'),
  (Join-Path $env:USERPROFILE 'Desktop'),
  (Join-Path $env:USERPROFILE 'OneDrive\Desktop')
) | Where-Object { $_ -and (Test-Path -LiteralPath $_ -ErrorAction SilentlyContinue) } | Select-Object -Unique
$cands = @()
foreach ($r in $startRoots) {
  $f = Get-ChildItem -LiteralPath $r -Filter '*.lnk' -Depth 2 -File -ErrorAction SilentlyContinue |
    Where-Object { $_.BaseName -ieq $pwaName -or $_.BaseName -ilike "*$pwaName*" }
  if ($f) { $cands += $f }
}
foreach ($r in $deskRoots) {
  $f = Get-ChildItem -LiteralPath $r -Filter '*.lnk' -File -ErrorAction SilentlyContinue |
    Where-Object { $_.BaseName -ieq $pwaName -or $_.BaseName -ilike "*$pwaName*" }
  if ($f) { $cands += $f }
}
$ordered = $cands | Sort-Object -Property @{ Expression = { $_.BaseName -ine $pwaName } }, FullName
if ($ordered) {
  $ws = New-Object -ComObject WScript.Shell
  foreach ($lnk in $ordered) {
    try {
      $sc = $ws.CreateShortcut($lnk.FullName)
      if ($sc.TargetPath -ilike '*msedge*') {
        Write-Host "Opening Edge PWA shortcut '$($lnk.BaseName)'..."
        if ($sc.Arguments) {
          Start-Process -FilePath $sc.TargetPath -ArgumentList $sc.Arguments | Out-Null
        } else {
          Start-Process -FilePath $sc.TargetPath | Out-Null
        }
        exit 0
      }
    } catch { continue }
  }
}
$edge = @(
  'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe',
  'C:\Program Files\Microsoft\Edge\Application\msedge.exe'
) | Where-Object { Test-Path $_ } | Select-Object -First 1
if ($edge) {
  Write-Host "Opening Edge app window ($url)..."
  Start-Process -FilePath $edge -ArgumentList "--app=`"$url`"" | Out-Null
} else {
  Write-Host "Open $url in your browser."
}
PS_EOF
              return 0
            fi

            if [[ -x "$edge_exe" ]]; then
              echo "Opening Edge app window ($url)..."
              nohup "$edge_exe" "--app=$url" >/dev/null 2>&1 &
              return 0
            fi
          elif command -v xdg-open >/dev/null 2>&1; then
            echo "Opening $url..."
            nohup xdg-open "$url" >/dev/null 2>&1 &
            return 0
          fi

          echo "Open $url in your browser."
        }

        load_state() {
          SAVED_DIR=""
          SAVED_MODE=""
          SAVED_STARTED=""
          if [[ -f "$STATE_FILE" ]]; then
            # shellcheck disable=SC1090
            source "$STATE_FILE" || true
          fi
        }

        stop_server() {
          local pid
          pid="$(get_listener_pid || true)"
          local has_tmux=0
          if tmux has-session -t "$SESSION" 2>/dev/null; then
            has_tmux=1
          fi

          if [[ -z "$pid" && "$has_tmux" -eq 0 ]]; then
            rm -f "$STATE_FILE"
            echo "No Marimo server is currently running on ''${HOST}:''${PORT}."
            return 0
          fi

          if [[ -n "$pid" ]]; then
            local comm
            comm="$(get_proc_name "$pid")"
            if [[ "$has_tmux" -eq 0 && ! "$comm" =~ ^(python|marimo|uv) ]]; then
              echo "Warning: refusing to stop PID $pid ($comm) on port $PORT because it does not appear to be Marimo." >&2
              return 1
            fi
          fi

          if [[ "$has_tmux" -eq 1 ]]; then
            echo "Stopping tmux session '$SESSION'..."
            tmux send-keys -t "$SESSION" C-c 2>/dev/null || true
            sleep 0.5
            tmux kill-session -t "$SESSION" 2>/dev/null || true
          fi

          pid="$(get_listener_pid || true)"
          if [[ -n "$pid" ]]; then
            echo "Stopping Marimo process (PID $pid)..."
            kill "$pid" 2>/dev/null || true
          fi

          local i
          for i in $(seq 1 25); do
            if [[ -z "$(get_listener_pid || true)" ]]; then
              break
            fi
            sleep 0.2
          done

          pid="$(get_listener_pid || true)"
          if [[ -n "$pid" ]]; then
            kill -9 "$pid" 2>/dev/null || true
          fi

          rm -f "$STATE_FILE"
          if [[ -n "$(get_listener_pid || true)" ]]; then
            echo "Warning: port $PORT is still in use after stop attempt." >&2
            return 1
          fi

          echo "Marimo server stopped."
          return 0
        }

        usage() {
          cat <<EOF
mrm — Detached NixOS/WSL Marimo launcher (tmux + uv/devenv + Edge PWA)

Usage:
  mrm [file.py] [marimo args...]   Start detached in \$PWD, copy token, open PWA/browser
  mrm -f | --force [...]           Stop existing server on port $PORT, then start in \$PWD
  mrm --sandbox | --no-sandbox     Override automatic project/sandbox mode detection
  mrm status                       Show running server status, PID, mode, and directory
  mrm open                         Re-open Edge PWA/browser and re-copy current token
  mrm attach                       Attach to the live tmux server log session ('$SESSION')
  mrm logs                         Print current session log
  mrm stop                         Stop the running Marimo server

Config (environment variables):
  MRM_HOST=$HOST   MRM_PORT=$PORT   MRM_PWA_NAME=$PWA_NAME
EOF
        }

        # Subcommand dispatch
        case "''${1:-}" in
          help|-h|--help|-\?)
            usage
            exit 0
            ;;
          status)
            pid="$(get_listener_pid || true)"
            load_state
            if [[ -z "$pid" ]]; then
              echo "Status : Stopped (nothing listening on ''${HOST}:''${PORT})"
              exit 0
            fi
            comm="$(get_proc_name "$pid")"
            echo "Status    : Running"
            echo "URL       : http://''${HOST}:''${PORT}"
            echo "Directory : ''${SAVED_DIR:-(started outside mrm)}"
            echo "Mode      : ''${SAVED_MODE:-unknown}"
            echo "Listener  : PID $pid ($comm)"
            if tmux has-session -t "$SESSION" 2>/dev/null; then
              echo "Tmux      : session '$SESSION' (run 'mrm attach' for live logs)"
            fi
            if [[ -n "$SAVED_STARTED" ]]; then
              echo "Started   : $SAVED_STARTED"
            fi
            if url_line="$(extract_token_line || true)" && [[ -n "$url_line" ]]; then
              echo "Token     : ''${url_line#*access_token=}"
            fi
            exit 0
            ;;
          stop)
            stop_server
            exit $?
            ;;
          attach)
            if ! tmux has-session -t "$SESSION" 2>/dev/null; then
              echo "No active tmux session '$SESSION'. Run 'mrm' to start one." >&2
              exit 1
            fi
            exec tmux attach-session -t "$SESSION"
            ;;
          open)
            if [[ -z "$(get_listener_pid || true)" ]]; then
              echo "Warning: no Marimo server is listening on ''${HOST}:''${PORT}. Run 'mrm' to start one." >&2
              exit 1
            fi
            if url_line="$(extract_token_line || true)" && [[ -n "$url_line" ]]; then
              tok="''${url_line#*access_token=}"
              if copy_clipboard "$tok"; then
                echo "Access token copied to clipboard: $tok"
              else
                echo "Access token: $tok"
              fi
            fi
            open_ui
            exit 0
            ;;
          logs)
            if [[ -f "$LOG_FILE" ]]; then
              cat "$LOG_FILE"
            else
              echo "No session log found at $LOG_FILE."
            fi
            exit 0
            ;;
        esac

        # Parse launcher flags while preserving unknown flags/files for Marimo
        FORCE=0
        SANDBOX_OVERRIDE=""
        EXPECTS_TOKEN=1
        EXTRA_ARGS=()

        for arg in "$@"; do
          case "$arg" in
            -f|--force|-Force)
              FORCE=1
              ;;
            --sandbox)
              SANDBOX_OVERRIDE="yes"
              ;;
            --no-sandbox)
              SANDBOX_OVERRIDE="no"
              ;;
            --no-token)
              EXPECTS_TOKEN=0
              EXTRA_ARGS+=("$arg")
              ;;
            *)
              EXTRA_ARGS+=("$arg")
              ;;
          esac
        done

        # Check for existing server on the configured port
        existing_pid="$(get_listener_pid || true)"
        if [[ -n "$existing_pid" ]]; then
          load_state
          existing_comm="$(get_proc_name "$existing_pid")"
          if [[ "$FORCE" -eq 0 ]]; then
            echo "Warning: port $PORT is already in use by PID $existing_pid ($existing_comm)." >&2
            echo "  Serving : ''${SAVED_DIR:-unknown directory}" >&2
            echo "  Actions : 'mrm open' | 'mrm attach' | 'mrm stop' | 'mrm -f' to restart here" >&2
            exit 1
          fi
          stop_server
        fi

        # Redirect uv project virtualenvs off Windows /mnt/<drive> mounts onto native WSL ext4
        if is_wsl && [[ "$PWD" =~ ^/mnt/[a-zA-Z](/|$) ]] && [[ -z "''${UV_PROJECT_ENVIRONMENT:-}" ]]; then
          slug="$(basename "$PWD" | tr -cs 'A-Za-z0-9._-' '_')"
          hash="$(printf '%s' "$PWD" | sha1sum | cut -c1-12)"
          export UV_PROJECT_ENVIRONMENT="$HOME/.cache/uv/wsl-venvs/''${slug}-''${hash}"
        fi

        # Choose execution mode: active venv/devenv > pyproject.toml > PEP 723 sandbox
        # Sandbox modes launch via `uvx` so Marimo's server and kernels stay on uv-managed
        # standalone Pythons (which use `/lib64/ld-linux-x86-64.so.2` / `nix-ld`) rather than
        # Nix's Python (which bypasses `nix-ld` when loading PyPI wheels like `pyzmq`).
        MODE=""
        CMD=()
        if [[ "$SANDBOX_OVERRIDE" == "yes" ]]; then
          MODE="sandbox (forced)"
          CMD=("uvx" "marimo" "edit" "--sandbox")
        elif [[ "$SANDBOX_OVERRIDE" == "no" ]]; then
          MODE="direct (no-sandbox)"
          CMD=("marimo" "edit" "--no-sandbox")
        elif [[ -n "''${VIRTUAL_ENV:-}" || -n "''${DEVENV_ROOT:-}" ]]; then
          if [[ -n "''${VIRTUAL_ENV:-}" && -x "$VIRTUAL_ENV/bin/marimo" ]]; then
            MODE="active-venv ($VIRTUAL_ENV)"
            CMD=("$VIRTUAL_ENV/bin/marimo" "edit")
          else
            MODE="active-env (uv run --active)"
            CMD=("uv" "run" "--active" "--with" "marimo" "marimo" "edit")
          fi
        elif [[ -f "$PWD/pyproject.toml" ]]; then
          MODE="project (uv run)"
          CMD=("uv" "run" "--with" "marimo" "marimo" "edit")
        else
          MODE="sandbox (uv PEP 723)"
          CMD=("uvx" "marimo" "edit" "--sandbox")
        fi

        CMD+=("--headless" "--host" "$HOST" "--port" "$PORT")
        if [[ ''${#EXTRA_ARGS[@]} -gt 0 ]]; then
          CMD+=("''${EXTRA_ARGS[@]}")
        fi

        mkdir -p "$STATE_DIR"
        : > "$LOG_FILE"

        cat > "$STATE_FILE" <<EOF
SAVED_DIR=$(printf '%q' "$PWD")
SAVED_MODE=$(printf '%q' "$MODE")
SAVED_STARTED=$(printf '%q' "$(date '+%Y-%m-%d %H:%M:%S')")
EOF

        # Ensure no stale tmux session remains
        tmux kill-session -t "$SESSION" 2>/dev/null || true

        # Build safely quoted command string for the detached tmux runner
        RUNNER="$STATE_DIR/run.sh"
        {
          echo "#!${pkgs.bash}/bin/bash"
          echo "set -uo pipefail"
          echo "export PATH=$(printf '%q' "$PATH")"
          echo "export PYTHONUNBUFFERED=1"
          echo "export UV_PYTHON_PREFERENCE=$(printf '%q' "''${UV_PYTHON_PREFERENCE:-managed}")"
          echo "export UV_PYTHON_DOWNLOADS=$(printf '%q' "''${UV_PYTHON_DOWNLOADS:-automatic}")"
          if [[ -n "''${NIX_LD:-}" ]]; then
            echo "export NIX_LD=$(printf '%q' "$NIX_LD")"
          elif [[ -e /run/current-system/sw/share/nix-ld/lib/ld.so ]]; then
            echo "export NIX_LD=/run/current-system/sw/share/nix-ld/lib/ld.so"
          fi
          if [[ -n "''${NIX_LD_LIBRARY_PATH:-}" ]]; then
            echo "export NIX_LD_LIBRARY_PATH=$(printf '%q' "$NIX_LD_LIBRARY_PATH")"
          elif [[ -d /run/current-system/sw/share/nix-ld/lib ]]; then
            echo "export NIX_LD_LIBRARY_PATH=/run/current-system/sw/share/nix-ld/lib"
          fi
          if [[ -n "''${UV_PROJECT_ENVIRONMENT:-}" ]]; then
            echo "export UV_PROJECT_ENVIRONMENT=$(printf '%q' "$UV_PROJECT_ENVIRONMENT")"
          fi
          if [[ -n "''${VIRTUAL_ENV:-}" ]]; then
            echo "export VIRTUAL_ENV=$(printf '%q' "$VIRTUAL_ENV")"
          fi
          echo "cd $(printf '%q' "$PWD")"
          printf 'printf "=== Marimo (%%s) in %%s ===\\n" %q %q\n' "$MODE" "$PWD"
          printf 'exec > >(tee -a %q) 2>&1\n' "$LOG_FILE"
          printf 'exec'
          for part in "''${CMD[@]}"; do
            printf ' %q' "$part"
          done
          printf '\n'
        } > "$RUNNER"
        chmod +x "$RUNNER"

        tmux new-session -d -s "$SESSION" -c "$PWD" "$RUNNER"

        echo "Starting Marimo ($MODE) in '$PWD' (http://''${HOST}:''${PORT})..."

        deadline=$(( $(date +%s) + TIMEOUT ))
        port_up_at=0
        url_line=""

        while (( $(date +%s) < deadline )); do
          if curl -sf --max-time 1 "http://''${HOST}:''${PORT}/health" >/dev/null 2>&1; then
            if (( port_up_at == 0 )); then
              port_up_at=$(date +%s)
            fi
            url_line="$(extract_token_line || true)"
            if [[ -n "$url_line" || "$EXPECTS_TOKEN" -eq 0 ]]; then
              break
            fi
            if (( $(date +%s) - port_up_at >= 3 )); then
              break
            fi
          fi
          if ! tmux has-session -t "$SESSION" 2>/dev/null; then
            echo "Error: Marimo exited prematurely. Run 'mrm logs' to inspect." >&2
            cat "$LOG_FILE" >&2 || true
            exit 1
          fi
          sleep 0.25
        done

        if ! curl -sf --max-time 1 "http://''${HOST}:''${PORT}/health" >/dev/null 2>&1; then
          echo "Warning: timed out waiting for Marimo on ''${HOST}:''${PORT}. Run 'mrm attach' or 'mrm logs'." >&2
          exit 1
        fi

        echo "Marimo is ready!"
        echo "  Directory : $PWD"
        echo "  Mode      : $MODE"
        echo "  Logs      : run 'mrm attach' (tmux session '$SESSION') or 'mrm logs'"
        if [[ -n "$url_line" ]]; then
          tok="''${url_line#*access_token=}"
          echo "  URL       : $url_line"
          if copy_clipboard "$tok"; then
            echo "  Token     : $tok  (copied to clipboard)"
          else
            echo "  Token     : $tok"
          fi
        else
          echo "  URL       : http://''${HOST}:''${PORT}"
        fi

        open_ui
      '';
    in
    {
      # --- UV & MARIMO CLI ---
      environment.systemPackages = [
        uvPkg
        marimoCli
        mrm
      ];

      # Prefer uv-managed standalone Pythons for multi-version flexibility while still
      # allowing Nix/devenv-provided interpreters when explicitly active.
      environment.sessionVariables = {
        UV_PYTHON_PREFERENCE = "managed";
        UV_PYTHON_DOWNLOADS = "automatic";
      };

      # --- NIX-LD DYNAMIC LIBRARIES FOR PREBUILT PYTHON WHEELS ---
      # Complements `programs.nix-ld.enable = true` (in core-base) so manylinux C/C++
      # wheels (numpy, scipy, torch, pyzmq, matplotlib, etc.) work cleanly via uv.
      programs.nix-ld.libraries = with pkgs; [
        stdenv.cc.cc.lib
        zlib
        zstd
        bzip2
        xz
        openssl
        libffi
        ncurses
        readline
        sqlite
        curl
        expat
        glib
        libGL
      ];

      # --- WSL /mnt/<drive> VENV REDIRECTION ---
      # When working inside Windows mounts (e.g. OneDrive under /mnt/c/...), keep uv
      # project virtualenvs on native WSL ext4 so installs stay fast and OneDrive never
      # syncs thousands of .venv files.
      programs.zsh.interactiveShellInit = lib.mkAfter ''
        if [[ -r /proc/sys/fs/binfmt_misc/WSLInterop || -n "''${WSL_DISTRO_NAME:-}" ]]; then
          _uv_wsl_chpwd() {
            if [[ "$PWD" =~ ^/mnt/[a-zA-Z](/|$) ]]; then
              if [[ -z "''${UV_PROJECT_ENVIRONMENT:-}" || "''${_UV_WSL_AUTO_VENV:-0}" == "1" ]]; then
                local slug hash
                slug="$(basename "$PWD" | tr -cs 'A-Za-z0-9._-' '_')"
                hash="$(printf '%s' "$PWD" | sha1sum | cut -c1-12)"
                export UV_PROJECT_ENVIRONMENT="$HOME/.cache/uv/wsl-venvs/''${slug}-''${hash}"
                export _UV_WSL_AUTO_VENV=1
              fi
            elif [[ "''${_UV_WSL_AUTO_VENV:-0}" == "1" ]]; then
              unset UV_PROJECT_ENVIRONMENT _UV_WSL_AUTO_VENV
            fi
          }
          autoload -Uz add-zsh-hook
          add-zsh-hook chpwd _uv_wsl_chpwd
          _uv_wsl_chpwd
        fi
      '';
    };
}
