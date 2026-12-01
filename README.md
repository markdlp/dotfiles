# Dotfiles

This repository contains personal configuration files for multiple machines.

## Structure

- `windows/` - Declarative configuration and application manifests for Windows (managed with [chezmoi](https://www.chezmoi.io/) via `.chezmoiroot`).
- `nix/` - Declarative NixOS system configurations organized via the **Dendritic Pattern**.

## Windows Setup (Chezmoi & Winget)

Windows dotfiles and software packages are managed with **chezmoi** and **winget**. The `.chezmoiroot` file directs chezmoi to map the `windows/` directory to your home profile (`~`) automatically.

### Clean Setup on a New Windows Machine

1. **Install Chezmoi** (via PowerShell):

   ```powershell
   winget install twpayne.chezmoi
   ```

2. **Initialize and Apply Dotfiles**:

   ```powershell
   chezmoi init https://github.com/markdlp/dotfiles.git
   chezmoi apply
   ```

   *(This applies `.wslconfig` (mirrored networking), `.gitconfig` (LF & LFS), Zed, Windows Terminal palettes, VS Code settings, installs extensions from `vscode-extensions.txt`, installs all applications declared in `my-winget-packages.json`, and sets up PowerShell).*

3. **Restore SSH Private Keys from Bitwarden**:

   ```powershell
   # Unlock Bitwarden session
   $env:BW_SESSION = (bw unlock --raw)
   # Download keys and lock down ACLs
   powershell -File "$HOME\restore_ssh_keys.ps1"
   ```

### Linux & NixOS-WSL Setup (SecretSpec & Bitwarden)

SSH keys and secrets are managed via **SecretSpec** and **Bitwarden**:

1. **Declarative Secret Declarations (`secretspec.toml`)**:
   The root `secretspec.toml` defines secrets mapping to your Bitwarden vault items (`bw://`).

2. **Zero-Disk Ephemeral Execution (Scoped)**:
   Run commands with private keys temporarily injected in memory (securely deleted on exit). Use scopes (`-S <target>`) so SecretSpec only resolves the secret needed for that host:
   ```zsh
   # Unlock Bitwarden vault session
   export BW_SESSION=$(bw unlock --raw)

   # Run remote deployment with ephemeral key targeting Waist (works from any directory)
   secretspec run -f ~/dotfiles/secretspec.toml -S waist -- nixos-rebuild switch --flake ~/dotfiles/nix#waist --target-host waist.local --sudo

   # Or load key straight into ssh-agent in-memory
   eval $(ssh-agent)
   secretspec get -f ~/dotfiles/secretspec.toml SSH_KEY_WAIST | ssh-add -
   ```

3. **Local SSH Key Restoration**:
   To sync or restore private keys into `~/.ssh/` with strict permissions (`chmod 600`):
   ```zsh
   ./scripts/restore_ssh_keys.sh
   ```


## NixOS & Dendritic Pattern

The `nix/` folder contains declarative system configurations for all Nix machines organized using the **Dendritic Pattern** with [flake-parts](https://github.com/hercules-ci/flake-parts) and [import-tree](https://github.com/denful/import-tree).

### Repository Layout

- `nix/flake.nix`: Minimal entry point importing dendritic aspects and hosts.
- `nix/aspects/`: Self-contained, auto-discovered feature modules (`core/`, `desktop/`, `hardware/`, `virtualisation/`, `dev/`, `wsl/`).
- `nix/hosts/`: Machine definitions and hardware specifications:
  - `body`: Desktop workstation (`x86_64-linux`, GNOME, NVIDIA, KVM/Whonix)
  - `waist`: Headless Raspberry Pi 4 (`aarch64-linux`, unstable channel, Docker)
  - `wsl`: Native NixOS on WSL instance (`x86_64-linux`, unstable channel)

### Deployment & Rebuilding

Configurations can be deployed and switched directly from **Body**, **Windows (NixOS-WSL)** over SSH, or locally on each physical machine.

> [!IMPORTANT]
> **Fast Rebuilds vs. Channel Upgrades:** Run `nixos-rebuild switch` on its own when applying dotfile edits so Nix reuses your pinned `flake.lock` and binary caches in seconds. Only run `nix flake update --flake ~/dotfiles/nix` intentionally when you want to pull newer upstream `nixpkgs` commits (which invalidates cached store paths and may trigger large downloads or uncached builds).

#### From Body or Windows (NixOS-WSL)

##### 1. Rebuild Local WSL

```zsh
sudo nixos-rebuild switch --flake ~/dotfiles/nix\#wsl
```

##### 2. Remote Deploy to Waist (Raspberry Pi 4) via SSH

Deploy to remote hosts using `--target-host` and `--sudo`. Derivations are evaluated and built locally on your PC via QEMU binfmt emulation (`aarch64-linux`), then pushed to the Pi over SSH.

###### A. From Body or NixOS-WSL Terminal

1. **Standard Deployment** (using keys restored in `~/.ssh/` via `./scripts/restore_ssh_keys.sh`):

   ```zsh
   nixos-rebuild switch --flake ~/dotfiles/nix\#waist --target-host waist.local --sudo
   ```

2. **Safe Pre-flight Check (Dry Run)**:
   Test evaluation and compilation without touching the live Pi:

   ```zsh
   # Build only (evaluates locally)
   nixos-rebuild build --flake ~/dotfiles/nix\#waist

   # Test remote activation plan without making changes
   nixos-rebuild dry-activate --flake ~/dotfiles/nix\#waist --target-host waist.local --sudo
   ```

3. **Ephemeral SecretSpec Deployment (Zero Disk Footprint)**:
   Injects the private key only for the duration of the deployment command:

   ```zsh
   export BW_SESSION=$(bw unlock --raw)
   secretspec run -f ~/dotfiles/secretspec.toml -S waist -- nixos-rebuild switch --flake ~/dotfiles/nix\#waist --target-host waist.local --sudo
   ```

###### B. From Windows PowerShell

You can trigger remote deployments directly from a Windows PowerShell prompt:

1. **Standard One-Liner**:

   ```powershell
   wsl -d nixos -- zsh -l -c "nixos-rebuild switch --flake ~/dotfiles/nix#waist --target-host waist.local --sudo"
   ```

2. **With Bitwarden Vault Forwarding (SecretSpec)**:

   ```powershell
   $env:BW_SESSION = (bw unlock --raw)
   wsl -d nixos -- zsh -l -c "BW_SESSION='$env:BW_SESSION' secretspec run -f ~/dotfiles/secretspec.toml -S waist -- nixos-rebuild switch --flake ~/dotfiles/nix#waist --target-host waist.local --sudo"
   ```

- **Body (Desktop Workstation - `x86_64-linux`):**
  When booted into Body (bare-metal dual-boot workstation), rebuild locally:

  ```zsh
  sudo nixos-rebuild switch --flake ~/dotfiles/nix\#body
  ```

> [!TIP]
>
> - **Updating Flake Inputs Intentionally**: When you explicitly want to upgrade system packages across channels, run `nix flake update --flake ~/dotfiles/nix` before rebuilding.
> - **Never use local `sudo` for remote deployments**: Do not run `sudo nixos-rebuild` when using `--target-host`; local `sudo` runs as `root` and will look in `/root/.ssh` instead of your user's `~/.ssh`. Remote privilege escalation is handled safely by the `--sudo` flag on the target host.
> - **Flags breakdown**:
>   - `--target-host`: The remote SSH target where the new system profile is activated (`waist.local` or `mark@waist.local`).
>   - `--build-host`: Leave unset so derivations are built locally on your desktop CPU via QEMU binfmt emulation instead of burdening the Pi.
>   - `--sudo`: Runs activation commands on the remote target using `sudo` without needing root SSH logins.
> - **Host resolution fallback**: If WSL2 cannot resolve `waist.local` via mDNS, ensure `networkingMode=mirrored` is set in `%USERPROFILE%\.wslconfig`, or use the static IP alias configured in `~/.ssh/config`.

##### 3. Rebuild Local WSL One-Liner from Windows PowerShell

```powershell
wsl -d nixos -u root -- zsh -l -c "nixos-rebuild switch --flake /home/mark/dotfiles/nix#wsl"
```

#### On-Device Local Rebuild (Fallback)

If you are physically logged into the target machine:

```zsh
# On Body (Desktop)
sudo nixos-rebuild switch --flake ~/dotfiles/nix\#body

# On Waist (Raspberry Pi 4)
sudo nixos-rebuild switch --flake ~/dotfiles/nix\#waist
```

### Detached & Background Deployments (Tmux & `job-run`)

Long-running commands (such as compiling the kernel for Waist or large system builds) can be launched in persistent, detached tmux sessions so you can close your terminal, disconnect, or monitor progress at your convenience.

#### 1. Fire-and-Forget Background Aliases

```zsh
# Rebuild Waist in background with persistent logs & desktop notification on finish
rebuild-waist-bg

# Rebuild Body in background
rebuild-body-bg

# Rebuild WSL in background
rebuild-wsl-bg
```

#### 2. Running Custom Tasks with `job-run`

```zsh
# Spawn detached with custom session name
job-run -s my-build "command to run"

# Spawn and attach immediately (Ctrl-Space then d to detach anytime)
job-run -a -s kernel-compile "make -j$(nproc)"
```

- **Logs**: Preserved automatically in `~/.local/state/tmux-jobs/<session>-<timestamp>.log`.
- **Completion**: Sends a desktop notification via `notify-send`, rings the terminal bell, and preserves the window with exit code and duration until you press `[Enter]`.

#### 3. Remote Session Management (`ssh-tmux`)

Safely attach or create a persistent tmux session on remote hosts without breaking non-interactive automation:

```zsh
# Connect to Waist with persistent 'main' session
ssh-tmux waist.local

# Connect to a named session
ssh-tmux waist.local kernel-work
```

#### 4. Tmux Keybindings Quick Pointer

See the [Terminal Stack & Keybindings (Kitty, Tmux, Vim, Zsh)](#terminal-stack--keybindings-kitty-tmux-vim-zsh) section below for the complete Kitty and Tmux shortcut lists and cross-tool comparison matrix.

---

## Terminal Stack & Keybindings (Kitty, Tmux, Vim, Zsh)

The terminal environment is intentionally layered so shortcuts **never collide** across tools:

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
> **Modifier Ownership:**
> - **Kitty** claims **`Ctrl+Shift`** (`kitty_mod`), leaving `Ctrl-Space`, `Ctrl-a/b`, and `Ctrl-h/j/k/l` untouched.
> - **Tmux** claims **`Ctrl-Space`** as its prefix and **`Ctrl-h/j/k/l`** via `vim-tmux-navigator`.
> - **Vim / Neovim** shares **`Ctrl-h/j/k/l`** (with `vim-tmux-navigator`) and uses **`Ctrl-w`** natively.

### Cross-Tool Functionality Matrix (Kitty vs. Tmux vs. Vim vs. Zsh)

| Functionality | Kitty (`kitty.nix`) | Tmux (`tmux.nix`) | Vim / Neovim | Zsh (`zsh.nix`) |
| :--- | :--- | :--- | :--- | :--- |
| **Side-by-Side Split** *(vertical divider)* | `Ctrl+Shift+\` *(or `Enter` auto)* | `Ctrl-Space` then `\|` | `Ctrl-w v` / `:vsplit` | — |
| **Top / Bottom Split** *(horizontal divider)* | `Ctrl+Shift+-` *(or `Enter` auto)* | `Ctrl-Space` then `-` | `Ctrl-w s` / `:split` | — |
| **Navigate Panes / Splits** | `Ctrl+Shift+h/j/k/l` | `Ctrl-h/j/k/l` *(or `Ctrl-\` prev)* | `Ctrl-w h/j/k/l` *(or `Ctrl-hjkl` w/ plugin)* | — |
| **Resize Panes / Splits** | `Ctrl+Shift+r` *(interactive mode)* | `Ctrl-Space` then `Ctrl-Arrow` | `Ctrl-w +/-` / `Ctrl-w </>` / `Ctrl-w =` | — |
| **Zoom / Stack Current Pane** | `Ctrl+Shift+z` *(stack layout)* | `Ctrl-Space` then `z` | `Ctrl-w _` + `Ctrl-w \|` | — |
| **Cycle Layouts** | `Ctrl+Shift+Space` | `Ctrl-Space` then `Space` | `Ctrl-w H/J/K/L` *(move split)* | — |
| **Close Pane / Split** | `Ctrl+Shift+w` | `Ctrl-Space` then `x` *(or `Ctrl-d`)* | `Ctrl-w c` / `:q` | `Ctrl-d` *(exit shell)* |
| **New Tab / Window** *(in current dir)* | `Ctrl+Shift+t` | `Ctrl-Space` then `c` | `:tabnew` | — |
| **Switch Tabs / Windows** | `Ctrl+Shift+Left` / `Right` | `Ctrl-Space` then `1`–`9` / `n` / `p` | `gT` / `gt` | — |
| **Last Tab / Window** | `Ctrl+Shift+Left` / `Right` | `Ctrl-Space` `Ctrl-Space` *(or `l`)* | `g<Tab>` | — |
| **Close Tab / Window** | `Ctrl+Shift+q` | `Ctrl-Space` then `&` | `:tabclose` | — |
| **Scrollback & Search** | `Ctrl+Shift+s` *(opens Neovim pager; `q` quits)* | `Ctrl-Space` then `[` *(`/` search, `q` quit)* | `/` or `?` *(`n`/`N` next/prev)* | `Ctrl-r` *(fzf/history)* |
| **Copy to System Clipboard** | `Ctrl+Shift+c` *(or drag-select)* | `Ctrl-Space` `[` → `v` → `y` *(OSC 52)* | `"+y` *(or `y` in scrollback pager)* | — |
| **Paste from Clipboard** | `Ctrl+Shift+v` | `Ctrl-Space` `]` *(or `Y` in copy mode)* | `"+p` / `Ctrl+Shift+v` in Insert | `Ctrl+Shift+v` |
| **Clear Screen** | — | `Ctrl-Space` then `Ctrl-l` | `:redraw!` | `Ctrl-l` |
| **Fuzzy Jump / Switcher** | `Ctrl+Shift+p` then `f`/`h`/`i`/`l` *(hints)* | `Ctrl-Space` then `f` *(`tmux-sessionizer`)* | `:find` / fzf plugin | `z <dir>` *(`zoxide`)* |
| **Reload Config** | `Ctrl+Shift+F5` | `tmux source /etc/tmux.conf` | `:source $MYVIMRC` | `exec zsh` |
| **Detach / Keep Running** | Minimize OS window | `Ctrl-Space` then `d` *(`tmux attach` back)* | `Ctrl-z` *(suspend; `fg` to resume)* | `job-run -s <name> "<cmd>"` |

---

### Kitty Keybindings Reference (`nix/aspects/desktop/kitty.nix`)

All Kitty shortcuts use `kitty_mod = Ctrl+Shift` unless noted otherwise.

#### Splits, Windows & Layouts
| Shortcut | Action |
| :--- | :--- |
| `Ctrl+Shift+Enter` | Open new split in current working directory (auto axis) |
| `Ctrl+Shift+\` | Open vertical split (side-by-side) in current working directory |
| `Ctrl+Shift+-` | Open horizontal split (top/bottom) in current working directory |
| `Ctrl+Shift+w` | Close current Kitty window/split |
| `Ctrl+Shift+h` / `j` / `k` / `l` | Focus neighboring Kitty window (Left / Down / Up / Right) |
| `Ctrl+Shift+r` | Enter interactive window resize mode |
| `Ctrl+Shift+z` | Toggle `stack` layout (zoom/unzoom active window) |
| `Ctrl+Shift+Space` | Cycle layouts (`splits`, `tall`, `fat`, `stack`, `grid`) |

#### Tabs (Top Powerline Bar)
| Shortcut | Action |
| :--- | :--- |
| `Ctrl+Shift+t` | Open new tab in current working directory |
| `Ctrl+Shift+q` | Close current tab |
| `Ctrl+Shift+Right` / `Left` | Switch to next / previous tab |
| `Ctrl+Shift+.` / `,` | Move current tab forward / backward |
| `Ctrl+Shift+Alt+t` | Rename / set custom tab title |

#### Scrollback, Shell Integration & Prompts
| Shortcut | Action |
| :--- | :--- |
| `Ctrl+Shift+s` | Open full scrollback in ANSI-aware Neovim pager (`kitty-scrollback-pager`; press `q` to close) |
| `Ctrl+Shift+g` | View last command output in pager |
| `Ctrl+Shift+x` / `n` | Jump to previous / next shell prompt |
| `Ctrl+Shift+Up` / `Down` | Scroll one line up / down |
| `Ctrl+Shift+PageUp` / `PageDown` | Scroll one page up / down |

#### Clipboard, Kittens & Pass-Through
| Shortcut | Action |
| :--- | :--- |
| `Ctrl+Shift+c` / `v` | Copy to / paste from system clipboard (`copy_on_select` is also enabled) |
| `Ctrl+Shift+u` | Open Unicode / Nerd Font glyph input picker (`kitten unicode_input`) |
| `Ctrl+Shift+e` | Open URLs using keyboard hints (`open_url_with_hints`) |
| `Ctrl+Shift+p` then `f` | Hints: pick and insert a file path |
| `Ctrl+Shift+p` then `h` | Hints: pick and insert a Git commit hash |
| `Ctrl+Shift+p` then `i` | Hints: pick and insert an IP address |
| `Ctrl+Shift+p` then `l` | Hints: pick and insert an entire line |
| `Ctrl+Shift+F5` | Reload `kitty.conf` |
| `Ctrl+Backspace` / `Ctrl+Delete` | Pass-through CSI-u sequences for Zsh word deletion |

> [!TIP]
> **Smart SSH in Kitty:** Running `ssh <host>` inside Kitty automatically invokes `kitten ssh` (aliases: `kssh` for explicit kitten SSH, `ssh-plain` to bypass).

---

### Tmux Keybindings Reference (`nix/aspects/core/tmux.nix`)

**Prefix:** `Ctrl-Space` (press `Ctrl-Space` then `Space` to send a literal `Ctrl-Space` to an inner app).

#### Sessions & Workspaces
| Shortcut | Action |
| :--- | :--- |
| `Ctrl-Space` then `f` | Fuzzy workspace switcher (`tmux-sessionizer` with `fzf`) |
| `Ctrl-Space` then `d` | Detach from current session (`tmux attach` or `tmux attach -t <name>` to reattach) |
| `Ctrl-Space` then `s` | Interactive session/window tree switcher |
| `Ctrl-Space` then `$` | Rename current session |
| `Ctrl-Space` then `Ctrl-s` | Save session layout & pane contents (`tmux-resurrect`, auto-saved every 15m via `continuum`) |
| `Ctrl-Space` then `Ctrl-r` | Restore saved session (`tmux-resurrect`, auto-restored on start via `continuum`) |

#### Panes & Windows (1-based indexing)
| Shortcut | Action |
| :--- | :--- |
| `Ctrl-Space` then `\|` | Side-by-side split in current working directory |
| `Ctrl-Space` then `-` | Top/bottom split in current working directory |
| `Ctrl-Space` then `c` | New window in current working directory |
| `Ctrl-h` / `j` / `k` / `l` *(no prefix)* | Seamless pane/split navigation across Tmux & Vim (`vim-tmux-navigator`) |
| `Ctrl-\` *(no prefix)* | Switch to previous Tmux pane / Vim split |
| `Ctrl-Space` then `Ctrl-l` | Clear terminal screen (replaces `Ctrl-l` inside Tmux) |
| `Ctrl-Space` then `z` | Zoom / unzoom active pane |
| `Ctrl-Space` then `Ctrl-Space` | Jump to last active window |
| `Ctrl-Space` then `1`–`9` / `n` / `p` | Switch window by number / next / previous |
| `Ctrl-Space` then `w` | Interactive window & pane preview tree |
| `Ctrl-Space` then `,` | Rename current window |
| `Ctrl-Space` then `x` / `&` | Close current pane / kill current window |
| `Ctrl-Space` then `Ctrl-Arrow` | Resize active pane |

#### Vi Copy Mode & Clipboard (`tmux-yank` + OSC 52)
| Shortcut | Action |
| :--- | :--- |
| `Ctrl-Space` then `[` | Enter Vi copy mode (`q` or `Esc` to exit) |
| `v` *(in copy mode)* | Begin selection |
| `y` *(in copy mode)* | Copy selection to system clipboard via OSC 52 & exit copy mode |
| `Y` / `M-y` *(in copy mode)* | Paste / copy & immediately paste |
| `!` *(in copy mode)* | Copy selection without trailing newline |
| `Ctrl-Space` then `y` | Copy current shell command line (`tmux-yank`) |
| `Ctrl-Space` then `Y` | Copy current pane working directory (`tmux-yank`) |
| `Ctrl-Space` then `]` | Paste most recent Tmux buffer |

---

### Zsh Line-Editing Reference (`nix/aspects/core/zsh.nix`)

| Shortcut | Action |
| :--- | :--- |
| `Ctrl+Backspace` | Delete word backward (`backward-kill-word`) |
| `Ctrl+Delete` | Delete word forward (`kill-word`) |
| `Ctrl+Left` / `Alt+Left` | Jump backward one word |
| `Ctrl+Right` / `Alt+Right` | Jump forward one word |
| `Home` / `End` | Jump to start / end of command line |
| `Shift+Tab` | Reverse cycle through completion menu |
| `Ctrl+l` | Clear screen *(use `Ctrl-Space` `Ctrl-l` inside Tmux)* |


