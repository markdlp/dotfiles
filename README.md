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

   # Run remote deployment with ephemeral key targeting Waist
   nix flake update --flake ~/dotfiles/nix && secretspec run -S waist -- nixos-rebuild switch --flake ~/dotfiles/nix#waist --target-host waist.local --sudo

   # Or load key straight into ssh-agent in-memory
   eval $(ssh-agent)
   secretspec get SSH_KEY_WAIST | ssh-add -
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

Configurations can be deployed and switched directly from your **Windows (NixOS-WSL)** environment over SSH, or locally on each physical machine.

#### From Windows (NixOS-WSL)

From within your NixOS-WSL terminal (pointing to your dotfiles repository):

##### 1. Rebuild Local WSL

```zsh
nix flake update --flake ~/dotfiles/nix && sudo nixos-rebuild switch --flake ~/dotfiles/nix\#wsl
```

##### 2. Remote Deploy to Waist (Raspberry Pi 4) via SSH

Deploy to remote hosts using `--target-host` and `--sudo`. Derivations are evaluated and built locally on your PC via QEMU binfmt emulation (`aarch64-linux`), then pushed to the Pi over SSH.

###### A. From NixOS-WSL Terminal

1. **Standard Deployment** (using keys restored in `~/.ssh/` via `./scripts/restore_ssh_keys.sh`):

   ```zsh
   nix flake update --flake ~/dotfiles/nix && nixos-rebuild switch --flake ~/dotfiles/nix\#waist --target-host waist.local --sudo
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
   nix flake update --flake ~/dotfiles/nix && secretspec run -S waist -- nixos-rebuild switch --flake ~/dotfiles/nix\#waist --target-host waist.local --sudo
   ```

###### B. From Windows PowerShell

You can trigger remote deployments directly from a Windows PowerShell prompt:

1. **Standard One-Liner**:

   ```powershell
   wsl -d nixos -- zsh -l -c "nix flake update --flake ~/dotfiles/nix && nixos-rebuild switch --flake ~/dotfiles/nix#waist --target-host waist.local --sudo"
   ```

2. **With Bitwarden Vault Forwarding (SecretSpec)**:

   ```powershell
   $env:BW_SESSION = (bw unlock --raw)
   wsl -d nixos -- zsh -l -c "nix flake update --flake ~/dotfiles/nix && BW_SESSION='$env:BW_SESSION' secretspec run -S waist -- nixos-rebuild switch --flake ~/dotfiles/nix#waist --target-host waist.local --sudo"
   ```

- **Body (Desktop Workstation - `x86_64-linux`):**
  When booted into Body (bare-metal dual-boot workstation), rebuild locally:

  ```zsh
  nix flake update --flake ~/dotfiles/nix && sudo nixos-rebuild switch --flake ~/dotfiles/nix\#body
  ```

> [!TIP]
>
> - **Never use local `sudo` for remote deployments**: Do not run `sudo nixos-rebuild` when using `--target-host`; local `sudo` runs as `root` and will look in `/root/.ssh` instead of your user's `~/.ssh`. Remote privilege escalation is handled safely by the `--sudo` flag on the target host.
> - **Flags breakdown**:
>   - `--target-host`: The remote SSH target where the new system profile is activated (`waist.local` or `mark@waist.local`).
>   - `--build-host`: Leave unset so derivations are built locally on your desktop CPU via QEMU binfmt emulation instead of burdening the Pi.
>   - `--sudo`: Runs activation commands on the remote target using `sudo` without needing root SSH logins.
> - **Host resolution fallback**: If WSL2 cannot resolve `waist.local` via mDNS, ensure `networkingMode=mirrored` is set in `%USERPROFILE%\.wslconfig`, or use the static IP alias configured in `~/.ssh/config`.

##### 3. Rebuild Local WSL One-Liner from Windows PowerShell

```powershell
wsl -d nixos -u root -- zsh -l -c "nix flake update --flake /home/mark/dotfiles/nix && nixos-rebuild switch --flake /home/mark/dotfiles/nix#wsl"
```

#### On-Device Local Rebuild (Fallback)

If you are physically logged into the target machine:

```zsh
# On Body (Desktop)
nix flake update --flake ~/dotfiles/nix && sudo nixos-rebuild switch --flake ~/dotfiles/nix\#body

# On Waist (Raspberry Pi 4)
nix flake update --flake ~/dotfiles/nix && sudo nixos-rebuild switch --flake ~/dotfiles/nix\#waist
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

#### 4. Tmux Keybindings Reference

- **Prefix**: `Ctrl-Space`
- **Fuzzy Workspace Switcher**: `Ctrl-Space` + `f` (runs `tmux-sessionizer` with `fzf`)
- **Vertical Split**: `Ctrl-Space` + `|` (opens in current working directory)
- **Horizontal Split**: `Ctrl-Space` + `-` (opens in current working directory)
- **New Window**: `Ctrl-Space` + `c` (opens in current working directory)
- **Vim Navigation**: `Ctrl-Space` + `h` / `j` / `k` / `l`
- **Vi Copy Mode**: `Ctrl-Space` + `[` (`v` to select, `y` to copy to system clipboard via OSC 52)
- **Detach Session**: `Ctrl-Space` + `d`
- **Reattach**: `tmux attach` or `tmux attach -t <name>`

