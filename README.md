# Dotfiles

Declarative multi-machine configurations for **NixOS** (`body`, `waist`, `wsl`) and **Windows** (`chezmoi` + `winget`).

## Repository Layout

- [`nix/`](nix/) — Declarative NixOS flake organized via the **Dendritic Pattern** (`flake-parts` + `import-tree`):
  - `body` — Dual-boot desktop workstation (`x86_64-linux`, `nixos-26.05`, GNOME, NVIDIA PRIME, KVM/Whonix)
  - `waist` — Headless Raspberry Pi 4 (`aarch64-linux`, `nixpkgs-unstable`, Docker, `ntfy-sh`)
  - `wsl` — Native NixOS on WSL2 (`x86_64-linux`, `nixpkgs-unstable`, Docker Desktop & `aarch64` cross-builder)
- [`windows/`](windows/) — Declarative Windows configuration and package manifests managed via [chezmoi](https://www.chezmoi.io/) (`.chezmoiroot`). See [`windows/README.md`](windows/README.md) for the `uv`-only Python workflow and maintenance guide.
- [`scripts/`](scripts/) — Zsh utilities for SSH key restoration, NixOS/GNOME housekeeping, launcher hygiene, and dual-boot sync.
- [`secretspec.toml`](secretspec.toml) — Declarative [SecretSpec](https://secretspec.dev) manifest backed by Bitwarden (`bw://`).

### Deep-Dive Documentation (`nix/doc/`)

Architecture internals, hardware notes, sandboxed workflows, and exhaustive shortcut tables live in [`nix/doc/`](nix/doc/):

| Guide | Contents |
| :--- | :--- |
| [`nix/doc/architecture.md`](nix/doc/architecture.md) | Dendritic `flake-parts` + `import-tree` pattern, channel strategy (`nixos-26.05` vs `unstable`), binary caches, Aspect-to-Host matrix, and host hardware quirks |
| [`nix/doc/deployments-and-secrets.md`](nix/doc/deployments-and-secrets.md) | Why `--sudo` avoids `libgit2` error 7, `aarch64` QEMU `binfmt` cross-building, `nixos-rebuild` flags, OpenSSH `Match exec` SecretSpec wiring, and mDNS troubleshooting |
| [`nix/doc/terminal-stack.md`](nix/doc/terminal-stack.md) | Complete per-tool Kitty, Tmux, and Zsh keybinding tables, plus `job-run`, `tmux-sessionizer`, smart `kitten ssh`, `kitty-scrollback-pager`, and OSC 52 internals |
| [`nix/doc/workstation-and-sandboxes.md`](nix/doc/workstation-and-sandboxes.md) | Bubblewrap-isolated MBSE suite (`capella`, `capella-online`, `scram`, `mbse-shell`), Whonix/KVM (`NixVirt`), NVIDIA PRIME offload, custom packages, and desktop hooks |
| [`nix/doc/maintenance-and-sync.md`](nix/doc/maintenance-and-sync.md) | Housekeeping & `.desktop` audit internals, backup snapshots, and dual-boot Minecraft instance sync (`ATLauncher` ↔ `PrismLauncher`) |

---

## Bootstrap & Credentials Setup

### 1. Windows Setup (`chezmoi` & `winget`)

```powershell
# 1. Install Chezmoi
winget install twpayne.chezmoi

# 2. Initialize & apply dotfiles (.wslconfig, .gitconfig, Terminal, VS Code, Zed, Winget packages, PowerShell)
chezmoi init https://github.com/markdlp/dotfiles.git
chezmoi apply

# 3. Restore SSH private keys from Bitwarden & lock down NTFS ACLs
$env:BW_SESSION = (bw unlock --raw)
powershell -File "$HOME\restore_ssh_keys.ps1"
```

### 2. Linux & NixOS-WSL SSH Keys (`SecretSpec` & Bitwarden)

You can either restore SSH keys onto disk (`0600`) or inject them ephemerally in memory via **SecretSpec**:

```zsh
# Option A: Restore keys to ~/.ssh/ (syncs from Windows .ssh under WSL, or pulls from Bitwarden)
~/dotfiles/scripts/restore_ssh_keys.sh

# Option B: Zero-disk ephemeral execution (OpenSSH auto-detects $SSH_KEY_<HOST> via Match exec)
export BW_SESSION=$(bw unlock --raw)
secretspec run -f ~/dotfiles/secretspec.toml -S waist -- ssh waist.local

# Option C: Load a Bitwarden key straight into an in-memory ssh-agent session
export BW_SESSION=$(bw unlock --raw)
eval "$(ssh-agent -s)"
secretspec get -f ~/dotfiles/secretspec.toml SSH_KEY_WAIST | ssh-add -
```

*(Available scopes in `secretspec.toml`: `waist`, `skull`, `github`, `all_ssh`.)*

---

## Deployment & Rebuilding (`nixos-rebuild`)

> [!IMPORTANT]
> - **Always run as `mark` with `--sudo` (never `-u root` or `sudo nixos-rebuild`)**: Running as `root` against `/home/mark/dotfiles` triggers `libgit2` repository ownership rejection (`error code = 7`) and looks in `/root/.ssh` instead of `~/.ssh`. Passing `--sudo` evaluates Git & builds as `mark` (`trusted-users`) and elevates **only** for activation.
> - **Fast Rebuilds vs. Channel Upgrades**: Plain `nixos-rebuild switch` reuses pinned `flake.lock` hashes in seconds. Only run `nix flake update --flake ~/dotfiles/nix` intentionally when upgrading upstream channels.

### A. From NixOS Terminal (`wsl` or `body`)

```zsh
# Rebuild local WSL instance
nixos-rebuild switch --flake ~/dotfiles/nix\#wsl --sudo

# Rebuild Body workstation (when booted into bare-metal Body)
nixos-rebuild switch --flake ~/dotfiles/nix\#body --sudo

# Remote deploy to Waist (compiled locally via QEMU aarch64 binfmt, activated over SSH)
nixos-rebuild switch --flake ~/dotfiles/nix\#waist --target-host waist.local --sudo

# Remote deploy to Waist with zero-disk ephemeral key (SecretSpec)
export BW_SESSION=$(bw unlock --raw)
secretspec run -f ~/dotfiles/secretspec.toml -S waist -- nixos-rebuild switch --flake ~/dotfiles/nix\#waist --target-host waist.local --sudo
```

#### Pre-Flight Dry Runs & Flake Updates

```zsh
# Compile Waist closure locally without touching the live Pi
nixos-rebuild build --flake ~/dotfiles/nix\#waist

# Preview which systemd services would restart on Waist without activating
nixos-rebuild dry-activate --flake ~/dotfiles/nix\#waist --target-host waist.local --sudo

# Intentionally bump all flake inputs (or pass a single input name before --flake)
nix flake update --flake ~/dotfiles/nix

# Fallback: on-device rebuild when logged directly into Waist
nixos-rebuild switch --flake ~/dotfiles/nix\#waist --sudo
```

### B. From Windows PowerShell

```powershell
# Rebuild local NixOS-WSL (runs as default user mark, elevates activation via --sudo)
wsl -d nixos -- zsh -l -c "nixos-rebuild switch --flake ~/dotfiles/nix#wsl --sudo"

# Remote deploy to Waist (using keys in ~/.ssh/)
wsl -d nixos -- zsh -l -c "nixos-rebuild switch --flake ~/dotfiles/nix#waist --target-host waist.local --sudo"

# Remote deploy to Waist with Bitwarden session forwarding (SecretSpec zero-disk)
$env:BW_SESSION = (bw unlock --raw)
wsl -d nixos -- zsh -l -c "BW_SESSION='$env:BW_SESSION' secretspec run -f ~/dotfiles/secretspec.toml -S waist -- nixos-rebuild switch --flake ~/dotfiles/nix#waist --target-host waist.local --sudo"
```

---

## Detached Jobs & Remote Sessions (`Tmux` Helpers)

Long-running builds and remote sessions are managed via helpers defined in [`nix/aspects/core/tmux.nix`](nix/aspects/core/tmux.nix) and [`nix/aspects/core/zsh.nix`](nix/aspects/core/zsh.nix):

```zsh
# Fire-and-forget background rebuilds (logs to ~/.local/state/tmux-jobs/, sends notify-send alert)
rebuild-wsl-bg
rebuild-body-bg
rebuild-waist-bg

# Run any custom command in a persistent detached Tmux session (-a to attach immediately)
job-run -s my-build "command to run"
job-run -a -s kernel-compile "make -j$(nproc)"

# Connect to a remote host and attach/create a persistent Tmux session (defaults to 'main')
ssh-tmux waist.local
ssh-tmux waist.local kernel-work
```

---

## System & Launcher Housekeeping (`scripts/`)

Interactive maintenance tools for pruning old Nix generations, optimizing `/nix/store`, and cleaning stale GNOME/Flatpak/PWA `.desktop` entries (details in [`nix/doc/maintenance-and-sync.md`](nix/doc/maintenance-and-sync.md)):

```zsh
# Full interactive checkup: disk usage, failed systemd units, Nix GC (5d), store optimise, journal vacuum & launcher audit
~/dotfiles/scripts/housekeep_system.zsh
~/dotfiles/scripts/housekeep_system.zsh --dry-run

# Read-only audit of .desktop launchers, MIME associations, imperative nix/flatpak installs & GNOME favorites
~/dotfiles/scripts/audit_launcher.zsh
~/dotfiles/scripts/audit_launcher.zsh --all

# Interactive launcher cleanup (backs up removed entries to ~/.local/state/housekeep-backups/ unless --purge is set)
~/dotfiles/scripts/clean_launcher.zsh --dry-run
~/dotfiles/scripts/clean_launcher.zsh
```

---

## Modern CLI Suite & Shell Aliases

Configured across all NixOS hosts in [`nix/aspects/core/base.nix`](nix/aspects/core/base.nix) and [`nix/aspects/core/zsh.nix`](nix/aspects/core/zsh.nix):

| Alias / Command | Underlying Tool | Purpose |
| :--- | :--- | :--- |
| `ls` / `ll` / `la` / `lt` | `eza` *(in `base.nix`)* | Icon/Git-aware directory listings and `--tree` view (`eza -la`, `eza --tree`) |
| `cat` | `bat` | Syntax-highlighted file viewer with Git diff gutters |
| `nano` | `micro` | Modern terminal text editor with standard keybindings |
| `grep` | `ripgrep` (`rg`) | Fast `.gitignore`-aware recursive regex search |
| `find` | `fd` | Fast user-friendly file finder |
| `z <query>` | `zoxide` | Frecency-based smart directory jumper |
| `du` / `df` | `dust` / `duf` | Visual disk tree analyzer and filesystem mount overview |
| `ps` / `top`, `htop` | `procs` / `btop` | Modern process table and interactive resource monitor |
| `watch` | `viddy` | Modern `watch` replacement with time-machine diffing and search |
| `dig` | `doggo` | Human-readable DNS client (supports DoH/DoT) |
| `xh` | `xh` | Fast HTTP/REST client (`curl` / HTTPie alternative) |
| `ouch` | `ouch` | Unified archive compression/decompression (`ouch decompress file.tar.zst`) |
| `sd` | `sd` | Intuitive find-and-replace CLI (`sed` alternative) |
| `tldr <cmd>` | `tealdeer` | Community-driven practical command examples |
| `delta` | `delta` | Syntax-highlighted pager for `git diff` / `git show` |

---

## Terminal Stack & Keybindings

Shortcuts are partitioned by modifier so layers never collide (see [`nix/doc/terminal-stack.md`](nix/doc/terminal-stack.md) for the full Kitty, Tmux, and Zsh per-tool reference tables):

```mermaid
flowchart LR
    K["Kitty Terminal
    Ctrl+Shift + key
    OS Windows, GPU Tabs, Scrollback Pager, Kittens"] --> T["Tmux Multiplexer
    Ctrl-Space + key / Ctrl-hjkl
    Persistent Sessions, Panes, Windows, Copy Mode"]
    T --> Z["Zsh (ZLE)
    Ctrl-Backspace / Del / Arrows
    Prompt & Line Editing"]
    T --> V["Vim / Neovim
    Ctrl-w + key / Ctrl-hjkl
    Buffer Splits & Scrollback Pager"]
```

> [!NOTE]
> - **Kitty** claims **`Ctrl+Shift`** (`kitty_mod`) and automatically upgrades interactive `ssh` sessions to `kitten ssh` (`kssh` / `ssh-plain` overrides).
> - **Tmux** claims **`Ctrl-Space`** as its prefix and **`Ctrl-h/j/k/l`** via `vim-tmux-navigator`.

### Cross-Tool Functionality Matrix

| Functionality | Kitty (`kitty.nix`) | Tmux (`tmux.nix`) | Vim / Neovim | Zsh (`zsh.nix`) |
| :--- | :--- | :--- | :--- | :--- |
| **Side-by-Side Split** *(vertical divider)* | `Ctrl+Shift+\` *(or `Enter` auto)* | `Ctrl-Space` then `\|` | `Ctrl-w v` / `:vsplit` | — |
| **Top / Bottom Split** *(horizontal divider)* | `Ctrl+Shift+-` *(or `Enter` auto)* | `Ctrl-Space` then `-` | `Ctrl-w s` / `:split` | — |
| **Navigate Panes / Splits** | `Ctrl+Shift+h/j/k/l` | `Ctrl-h/j/k/l` *(or `Ctrl-\` prev)* | `Ctrl-w h/j/k/l` *(or `Ctrl-hjkl`)* | — |
| **Resize Panes / Splits** | `Ctrl+Shift+r` *(interactive)* | `Ctrl-Space` then `Ctrl-Arrow` | `Ctrl-w +/-` / `Ctrl-w </>` / `=` | — |
| **Zoom / Stack Current Pane** | `Ctrl+Shift+z` *(stack layout)* | `Ctrl-Space` then `z` | `Ctrl-w _` + `Ctrl-w \|` | — |
| **Cycle Layouts** | `Ctrl+Shift+Space` | `Ctrl-Space` then `Space` | `Ctrl-w H/J/K/L` *(move split)* | — |
| **Close Pane / Split** | `Ctrl+Shift+w` | `Ctrl-Space` then `x` *(or `Ctrl-d`)* | `Ctrl-w c` / `:q` | `Ctrl-d` *(exit shell)* |
| **New Tab / Window** *(in current dir)* | `Ctrl+Shift+t` | `Ctrl-Space` then `c` | `:tabnew` | — |
| **Switch Tabs / Windows** | `Ctrl+Shift+Left` / `Right` | `Ctrl-Space` then `1`–`9` / `n` / `p` | `gT` / `gt` | — |
| **Last Tab / Window** | `Ctrl+Shift+Left` / `Right` | `Ctrl-Space` `Ctrl-Space` *(or `l`)* | `g<Tab>` | — |
| **Close Tab / Window** | `Ctrl+Shift+q` | `Ctrl-Space` then `&` | `:tabclose` | — |
| **Scrollback & Search** | `Ctrl+Shift+s` *(Neovim pager; `q` quits)* | `Ctrl-Space` then `[` *(`/` search, `q` quit)* | `/` or `?` *(`n`/`N` next/prev)* | `Ctrl-r` *(history)* |
| **Copy to System Clipboard** | `Ctrl+Shift+c` *(or drag-select)* | `Ctrl-Space` `[` → `v` → `y` *(OSC 52)* | `"+y` *(or `y` in scrollback pager)* | — |
| **Paste from Clipboard** | `Ctrl+Shift+v` | `Ctrl-Space` `]` *(or `Y` in copy mode)* | `"+p` / `Ctrl+Shift+v` in Insert | `Ctrl+Shift+v` |
| **Clear Screen** | — | `Ctrl-Space` then `Ctrl-l` | `:redraw!` | `Ctrl-l` |
| **Fuzzy Jump / Switcher** | `Ctrl+Shift+p` then `f`/`h`/`i`/`l` *(hints)* | `Ctrl-Space` then `f` *(`tmux-sessionizer`)* | `:find` | `z <dir>` *(`zoxide`)* |
| **Reload Config** | `Ctrl+Shift+F5` | `tmux source /etc/tmux.conf` | `:source $MYVIMRC` | `exec zsh` |
| **Detach / Keep Running** | Minimize OS window | `Ctrl-Space` then `d` *(`tmux attach`)* | `Ctrl-z` *(`fg` to resume)* | `job-run -s <name> "<cmd>"` |
