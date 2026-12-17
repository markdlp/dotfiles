# Windows Dotfiles & NixOS-WSL Python Workflow

Windows dotfiles are managed declaratively with **chezmoi** (`.chezmoiroot` = `windows/`) and **winget** (`my-winget-packages.json`).

## Zero Native Python on Windows (NixOS-WSL Only)

Native Windows Python and `uv` are intentionally **not** installed (`astral-sh.uv` is removed from `my-winget-packages.json`). Running Python virtualenvs and bytecode compilation on Windows NTFS + Defender causes severe small-file slowdowns and OS-specific wheel issues.

Instead, all Python, `uv`, `devenv`, and Marimo workloads live declaratively inside **NixOS-WSL** (`nix/aspects/dev/python.nix` + `nix/aspects/dev/devenv.nix`, shared with `body`):

- **Fast Linux ext4 & `nix-ld`**: `uv` runs natively on Linux with `programs.nix-ld.libraries` configured so manylinux C/C++ scientific wheels (`numpy`, `scipy`, `torch`, `pyzmq`, `matplotlib`) work cleanly.
- **OneDrive `/mnt/c` protection**: Whenever you enter a Windows mount (`/mnt/<drive>/...`) in WSL Zsh or via `mrm`, `UV_PROJECT_ENVIRONMENT` automatically redirects `.venv` onto native WSL ext4 (`~/.cache/uv/wsl-venvs/<slug>-<hash>`), keeping installs fast and preventing OneDrive from syncing thousands of package files.
- **Mirrored networking + WSL interop**: Because `windows/dot_wslconfig` enables `networkingMode=mirrored` and `nix/aspects/wsl/default.nix` enables `wsl.interop`, Marimo running inside WSL on `127.0.0.1:2718` is directly reachable from your Windows Microsoft Edge PWA (`http://localhost:2718/`), copies session tokens via `clip.exe`, and opens the Edge PWA automatically.

---

## Day-to-Day Workflow

### 1. Marimo Notebooks (`mrm`) — From PowerShell or WSL

`windows/readonly_Documents/PowerShell/marimo.ps1` (dot-sourced from `Microsoft.PowerShell_profile.ps1`) is a thin PowerShell shim that forwards your current Windows directory (`--cd $PWD`) and arguments straight into `wsl -d nixos -- mrm`. You can invoke `mrm` identically from **Windows PowerShell**, **WSL Zsh**, or bare-metal **`body` Zsh**:

```powershell
# Start Marimo in the current directory (auto-detects devenv/venv, pyproject.toml, or PEP 723 --sandbox),
# copies the random per-session token to the Windows clipboard, and opens your installed Edge PWA
mrm
mrm FEEL.py
mrm --sandbox FEEL.py

# Inspect running server (PID, mode, directory, token), attach to live tmux logs, or re-open the PWA
mrm status
mrm attach
mrm open
mrm logs

# Stop the detached tmux server, or force-restart it in a new directory
mrm stop
mrm -Force
```

Override defaults in `windows/readonly_Documents/PowerShell/marimo.ps1` or via environment variables (`$env:MRM_HOST`, `$env:MRM_PORT`, `$env:MRM_PWA_NAME`, `$env:MRM_PWA_APP_ID`, `$env:MRM_PWA_PROFILE`).

*(For cross-device scratchpads and homelab/RTL-SDR notebooks without touching a terminal, `waist` also hosts an on-demand Nix-managed Marimo server at `http://waist.local:2718` via `services-marimo`.)*

### 2. Standalone Scripts & Projects (Inside NixOS-WSL)

```zsh
# Run a script with ephemeral PyPI dependencies (managed Python downloaded automatically)
uv run --with requests,scipy script.py

# Add PEP 723 inline dependencies to a script or notebook
uv add --script script.py scipy numpy

# Initialize a multi-file project (use ~/projects on native ext4 for best I/O)
uv init my-project && cd my-project
uv add scipy matplotlib
uv run main.py

# For strict Nix-level C/system library isolation, initialize a devenv shell
devenv init
```

### 3. OMNeT++ NixOS-WSL Launcher (`omnetpp` & `opp`)

OMNeT++ 6.5.0 is built declaratively inside NixOS (`dev-omnetpp` on both `body` and `wsl`) rather than in a standalone `opp_env.wsl` container. On Windows, `wsl.startMenuLaunchers = true` exposes **OMNeT++ IDE** directly in the Windows Start Menu via WSLg, and `windows/readonly_Documents/PowerShell/omnetpp.ps1` provides PowerShell helpers explicitly pinned to `wsl.exe -d nixos` (never relying on whichever WSL distribution is set as default):

```powershell
# Launch the graphical OMNeT++ Eclipse IDE via WSLg (detached in background)
omnetpp

# Open an interactive NixOS Zsh shell directly inside ~/Workspaces/omnetpp
opp

# List or materialize writable upstream OMNeT++ samples (e.g. tictoc, aloha) out of /nix/store
opp samples
opp samples copy tictoc

# Attach Windows VS Code (Remote-WSL) directly to ~/Workspaces/omnetpp in nixos
opp code

# Run any OMNeT++ CLI or OpenMPI command inside ~/Workspaces/omnetpp
opp run opp_run -v
```

---

## Maintenance & Notes

- **WSL Python & cache housekeeping** (inside NixOS-WSL):
  ```zsh
  uv python upgrade
  uv python list --only-installed
  uv cache prune
  ```
- **Microsoft Store stubs**: Windows includes `python.exe` / `python3.exe` App Execution Alias stubs in `%LOCALAPPDATA%\Microsoft\WindowsApps`. If you never want bare `python` in PowerShell to launch the Microsoft Store, toggle them off under *Settings → Apps → Advanced app settings → App execution aliases*.
- **Untrusted code**: Virtual environments isolate packages, not the OS. Use **Docker devcontainers** (or Windows Sandbox / KVM on `body`) for untrusted code.
