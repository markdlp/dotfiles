# Windows Dotfiles & Python (`uv`) Workflow

Windows dotfiles are managed declaratively with **chezmoi** (`.chezmoiroot` = `windows/`) and **winget** (`my-winget-packages.json`).

## Python on Windows: Zero Global Python (`uv`-Only)

Instead of installing a global Python interpreter that can pollute `Program Files`, `PATH`, and global `site-packages`, Python is managed exclusively through **[`uv`](https://docs.astral.sh/uv/)** (`astral-sh.uv` in `my-winget-packages.json`).

### Configuration (`%APPDATA%\uv\uv.toml`)

Deployed automatically from `windows/AppData/Roaming/uv/uv.toml`:

```toml
python-preference = "only-managed"
python-downloads = "automatic"
```

- **`only-managed`**: `uv` strictly ignores embedded Pythons bundled by Visual Studio, Blender, MATLAB, or WindowsApps stubs.
- **`automatic`**: `uv` downloads self-contained Python builds on demand into `%APPDATA%\uv\python`, and caches wheels/ephemeral environments in `%LOCALAPPDATA%\uv\cache`.
- **No global `python` on `PATH`**: Everything runs through `uv run` or `uvx`, preventing accidental global `pip install` pollution.

---

## Day-to-Day Workflow

### 1. Running Standalone Scripts

```powershell
# Run a script using the latest uv-managed Python
uv run script.py

# Run a script with ephemeral PyPI dependencies (nothing installed globally)
uv run --with requests,scipy script.py

# Run a script with a specific Python version
uv run --python 3.13 script.py
```

### 2. Self-Contained Scripts (PEP 723 Inline Dependencies)

Embed dependencies directly inside a `.py` file so it stays reproducible without a separate `venv` or `requirements.txt`:

```powershell
# Adds an inline dependency header to script.py
uv add --script script.py scipy numpy

# Runs script.py in an automatic, isolated environment matching its header
uv run script.py
```

### 3. Quick Scientific & Notebook Sessions (`scipy`, `jupyterlab`, `marimo`)

Launch an isolated notebook UI without installing anything permanently:

```powershell
# JupyterLab with SciPy
uv run --with scipy,jupyterlab jupyter lab

# Marimo reactive notebook (with per-notebook sandboxing)
uvx marimo edit --sandbox
```

#### Detached Marimo Launcher (`mrm`) + Microsoft Edge PWA

`windows/readonly_Documents/PowerShell/marimo.ps1` (dot-sourced from `Microsoft.PowerShell_profile.ps1`) provides `mrm`, which launches `uvx marimo edit --sandbox --headless` in a new Windows Terminal tab for the current directory, copies Marimo's per-session random access token to your clipboard, and opens your installed Edge PWA:

```powershell
# Start Marimo in the current project directory, copy token, open Edge PWA
mrm
mrm analysis.py --watch

# Inspect running server (PID, directory, token) or re-open the PWA
mrm status
mrm open
mrm logs

# Stop the detached server, or force-restart it in a new directory
mrm stop
mrm -Force
```

Set your custom local IP, port, and Edge PWA shortcut name (or explicit `--app-id` / profile directory) at the top of `windows/readonly_Documents/PowerShell/marimo.ps1`, or override them via environment variables:

- `$env:MRM_HOST` (default `127.0.0.1`)
- `$env:MRM_PORT` (default `2718`)
- `$env:MRM_PWA_NAME` (default `Marimo` — auto-discovers the matching Edge `.lnk` shortcut in Start Menu / Desktop)
- `$env:MRM_PWA_APP_ID` / `$env:MRM_PWA_PROFILE` (optional explicit Edge `--app-id` and `--profile-directory`)

*(For cross-device scratchpads and homelab/RTL-SDR notebooks without touching a terminal, `waist` also hosts an on-demand Nix-managed Marimo server at `http://waist.local:2718` via `services-marimo`.)*

### 4. One-Off Python CLI Tools (`uvx`)

Run Python CLI tools in ephemeral environments without cluttering your system:

```powershell
uvx ruff check .
uvx httpie https://example.com
```

### 5. Working in a Multi-File Project

```powershell
# Initialize a new project with a local .venv and uv.lock
uv init my-project
cd my-project
uv add scipy matplotlib
uv run main.py
```

---

## Maintenance & Housekeeping

Keep Python up to date and prevent old versions or wheel caches from accumulating:

```powershell
# Update uv itself (along with other winget packages)
winget upgrade astral-sh.uv

# Upgrade managed Python installations to the latest patch releases in-place
uv python upgrade

# List installed uv-managed Python versions
uv python list --only-installed

# Remove an older Python version you no longer need
uv python uninstall 3.12

# Prune unused cached wheels and ephemeral environments
uv cache prune
```

---

## Limitations & Safety Boundaries

- **Not a security sandbox**: Virtual environments isolate *packages and interpreter versions*, **not** your OS, filesystem, SSH keys, or network. Any script run via `uv run` executes with your full Windows user privileges. Continue using **WSL + Docker devcontainers** (or Windows Sandbox) for untrusted or unaudited code.
- **Linux-native scientific stacks**: Packages with pre-built Windows wheels (`scipy`, `numpy`, `matplotlib`, `jupyterlab`, `marimo`) work natively out of the box. Libraries with heavy Linux/OpenCL/C++ build dependencies (e.g., `bempp`) are better kept in Docker containers.
- **Microsoft Store stubs**: Windows includes `python.exe` / `python3.exe` App Execution Alias stubs in `%LOCALAPPDATA%\Microsoft\WindowsApps`. If you never want bare `python` to launch the Microsoft Store, toggle them off under *Settings → Apps → Advanced app settings → App execution aliases*.
