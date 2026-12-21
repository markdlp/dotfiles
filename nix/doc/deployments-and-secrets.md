# Deployments, SSH Hardening & SecretSpec Internals

This guide explains the mechanics behind local and remote `nixos-rebuild` workflows, why privilege elevation must use `--sudo` rather than `-u root` or leading `sudo`, and how **SecretSpec** + **Bitwarden** wire zero-disk ephemeral SSH keys into OpenSSH.

---

## 1. Privilege Elevation & Avoiding `libgit2` Ownership Errors

### Why `-u root` and `sudo nixos-rebuild` Fail on Flake Repos

Running `nixos-rebuild` directly as `root` (for example `wsl -d nixos -u root -- ...` or `sudo nixos-rebuild switch --flake ~/dotfiles/nix#wsl`) executes the `nix` CLI as `uid 0` (`root`) against a Git working tree owned by `mark` (`uid 1000`).

1. **`libgit2` Safe-Directory Rejection (`error code = 7`)**: Modern Nix uses `libgit2` with owner validation enabled (CVE-2022-24765 mitigation). Because `/home/mark/dotfiles` is owned by `mark` rather than `root`, `libgit2` aborts immediately with:
   ```text
   error: opening Git repository "/home/mark/dotfiles": repository path '/home/mark/dotfiles' is not owned by current user (libgit2 error code = 7)
   ```
2. **Wrong SSH Client Context**: Running as `root` causes SSH operations to look in `/root/.ssh/` instead of `/home/mark/.ssh/` and ignores any user-scoped `BW_SESSION` / `SSH_KEY_*` environment variables.

### How `--sudo` Solves Both Cleanly

[`aspects/core/base.nix`](../aspects/core/base.nix) configures two settings that work together:

```nix
nix.settings.trusted-users = [ "root" "mark" ];
security.sudo.wheelNeedsPassword = false;
```

When you invoke `nixos-rebuild switch --flake ~/dotfiles/nix#<host> --sudo` **as user `mark`**:
- **Evaluation & Building (`uid 1000`)**: `nix` reads `/home/mark/dotfiles` as its true owner (`mark`), uses `mark`'s Git and SSH configuration, and submits trusted builds to `nix-daemon`.
- **Activation (`--elevate=sudo`)**: Only the final profile registration (`nix-env -p /nix/var/nix/profiles/system`) and `switch-to-configuration` step are wrapped in `sudo` (or `systemd-run` remotely).

This makes local (`wsl`, `body`) and remote (`waist`) deployments completely uniform.

---

## 2. Off-Device Cross-Building (`wsl` / `body` → `waist`)

Both `body` and `wsl` register `boot.binfmt.emulatedSystems = [ "aarch64-linux" ]`. When deploying to `waist` (Raspberry Pi 4):

```mermaid
sequenceDiagram
    participant Dev as wsl / body (x86_64-linux)
    participant Cache as cache.nixos.org
    participant Pi as waist.local (aarch64-linux)

    Dev->>Dev: Evaluate ~/dotfiles/nix#waist as user mark
    Dev->>Cache: Fetch prebuilt aarch64 store paths
    Dev->>Dev: Compile uncached derivations via QEMU binfmt
    Dev->>Pi: Copy closure over SSH (mark@waist.local)
    Dev->>Pi: Activate system profile via --sudo
```

### `nixos-rebuild` Subcommands & Flags Reference

| Subcommand / Flag | Behavior |
| :--- | :--- |
| `switch` | Builds, sets as boot default, and activates the new configuration immediately. |
| `boot` | Builds and sets as boot default, deferring activation until next reboot (safer for major kernel/NVIDIA/GDM upgrades on `body`). |
| `test` | Builds and activates immediately without adding a boot menu entry (reverts on reboot). |
| `build` | Evaluates and builds `./result` locally without activating or connecting to a remote host. |
| `dry-activate` | Builds and connects to the target host to print which systemd units *would* restart/reload without mutating state. |
| `--target-host <host>` | Copies the built closure over SSH to `<host>` and activates it there. |
| `--build-host <host>` | Delegates compilation to a remote builder. **Leave unset** when deploying to `waist` so your desktop CPU handles compilation instead of the Pi's SD card and 4 GB RAM. |
| `--sudo` | Alias for `--elevate=sudo`; elevates only the activation step on local or remote targets. |

### Updating Flake Inputs Selectively

- **Update all inputs** (triggers full channel bump):
  ```zsh
  nix flake update --flake ~/dotfiles/nix
  ```
- **Update a single input** (e.g., refresh `llm-agents` without bumping `nixpkgs`):
  ```zsh
  nix flake update llm-agents --flake ~/dotfiles/nix
  ```

### Rebuilding `waist` from Windows/WSL With Out-of-Tree Modules on `body`

If `waist` currently runs an extra service deployed from `body` that is **not** declared in your Windows/WSL `~/dotfiles` checkout (for example `40c3` / `ticket-monitor.service`, whose runtime env file `/root/ticket-monitor.env` already resides on `waist`), running `nixos-rebuild switch --flake ~/dotfiles/nix#waist` from WSL will deactivate and remove that unit. For simply restarting stopped services without rebuilding, use Section 3.4 of [`maintenance-and-sync.md`](./maintenance-and-sync.md#34-auditing--reactivating-stopped-services-without-rebuilding) instead.

When you *do* need a full rebuild from Windows without booting into `body`:

> [!TIP]
> **Automated PowerShell helper**: From Windows PowerShell (after `chezmoi apply`), you can replace steps 2, 3, and 5 below with **`body mount`** (bare attach + `mount -o ro,noload` at `/mnt/wsl/body`, accessible at `\\wsl.localhost\nixos\mnt\wsl\body`), **`body shell`** / **`body status`**, and **`body unmount`** (sync + unmount + detach). See [`windows/readonly_Documents/PowerShell/body-mount.ps1`](../../windows/readonly_Documents/PowerShell/body-mount.ps1) and [`windows/README.md`](../../windows/README.md). The manual steps remain below as a low-level reference.

1. **Pre-flight drift check** — compare active units and preview what a switch would stop:
   ```zsh
   nixos-rebuild dry-activate --flake ~/dotfiles/nix#waist --target-host waist.local --sudo
   ssh waist.local 'ls /etc/systemd/system/multi-user.target.wants'
   ```
2. **Attach `body`'s disk from an elevated (Administrator) Windows PowerShell**:
   ```powershell
   # Identify disk number and Linux GPT partition ({0fc63daf-8483-4772-8e79-3d69d8477de4})
   Get-CimInstance Win32_DiskDrive | Select-Object DeviceID, Model, Size, Partitions | Format-Table -AutoSize
   Get-Partition | Select-Object DiskNumber, PartitionNumber, DriveLetter, Size, Type, GptType | Format-Table -AutoSize

   # Recommended: attach bare so you can mount read-only inside WSL without dirtying the ext4 journal
   wsl --mount \\.\PhysicalDrive<N> --bare
   ```
   *(Single-command alternative if you prefer WSL to auto-mount at `/mnt/wsl/body`: `wsl --mount \\.\PhysicalDrive<N> --partition <P> --type ext4 --name body`.)*
3. **Mount `body`'s root ext4 partition read-only inside NixOS-WSL** *(UUID `8a9f121f-7caa-4d18-a0fb-3e06fb3f4a18` from [`hosts/body/hardware-configuration.nix`](../hosts/body/hardware-configuration.nix); `cryptsetup` and `lvm2` are preinstalled in [`aspects/wsl/default.nix`](../aspects/wsl/default.nix))*:
   ```zsh
   lsblk -f
   sudo mkdir -p /mnt/wsl/body
   sudo mount -o ro /dev/disk/by-uuid/8a9f121f-7caa-4d18-a0fb-3e06fb3f4a18 /mnt/wsl/body
   ls -la /mnt/wsl/body/home/mark
   ```
4. **Integrate the module, re-verify with `dry-activate`, and deploy**:
   - Copy or import the service module / flake input from `/mnt/wsl/body/home/mark/...` into WSL's `~/dotfiles` and run `jj status` so colocated Git tracks any new `.nix` files for flake evaluation.
   - Re-run `nixos-rebuild dry-activate --flake ~/dotfiles/nix#waist --target-host waist.local --sudo` and confirm `ticket-monitor.service` (or other out-of-tree units) is no longer listed under `would stop the following units:`.
   - Deploy with `nixos-rebuild switch --flake ~/dotfiles/nix#waist --target-host waist.local --sudo`.
5. **Cleanly detach before rebooting into bare-metal `body`**:
   ```zsh
   sudo umount /mnt/wsl/body
   ```
   ```powershell
   wsl --unmount \\.\PhysicalDrive<N>
   ```

---

## 3. SecretSpec + Bitwarden Ephemeral SSH Architecture

### Manifest Design ([`secretspec.toml`](../../secretspec.toml))

The root [`secretspec.toml`](../../secretspec.toml) pairs SecretSpec (`0.21+`) with the Bitwarden CLI provider (`bw://`):

- **`as_path = true`**: Instead of exposing multiline PEM/OpenSSH private key contents as raw environment strings, SecretSpec writes the resolved key into a restricted temporary file (`0600`) for the lifetime of the child process, sets `$SSH_KEY_<HOST>` to that file path, and deletes the file as soon as the command exits.
- **`required = false` + `[scopes.<target>]`**: Keys are marked `required = false` in `[profiles.default]` and grouped under explicit scopes (`waist`, `skull`, `github`, `all_ssh`). Passing `-S waist` resolves **only** `SSH_KEY_WAIST` from Bitwarden.
- **`-f ~/dotfiles/secretspec.toml`**: Passing `-f` (or `SECRETSPEC_FILE`) allows running `secretspec` from any working directory outside `~/dotfiles`.

### Dynamic OpenSSH `Match exec` Wiring ([`aspects/core/base.nix`](../aspects/core/base.nix))

`programs.ssh.extraConfig` automatically detects whether an ephemeral SecretSpec key is present in the environment before falling back to on-disk keys:

```sshconfig
# 1. Ephemeral zero-disk path (active inside `secretspec run -S waist -- ...`)
Match host myWaist,waist.local exec "test -n \"$SSH_KEY_WAIST\""
  IdentityFile ${SSH_KEY_WAIST}

# 2. Standard host definition & on-disk fallback
Host myWaist waist.local
  HostName waist.local
  User mark
  IdentityFile ~/.ssh/id_myWaist
  IdentityFile ~/.ssh/id_ed25519
```

Because this logic lives inside `/etc/ssh/ssh_config`, **any** OpenSSH consumer (`nixos-rebuild`, `ssh`, `ssh-tmux`, `scp`, `rsync`, `git`) transparently uses the ephemeral key whenever invoked under `secretspec run -S <scope>`.

### Alternative: Loading Keys into an In-Memory `ssh-agent`

If you plan to run several interactive SSH/Git commands in one terminal session without keeping keys on disk or prefixing every command with `secretspec run`:

```zsh
export BW_SESSION=$(bw unlock --raw)
eval "$(ssh-agent -s)"
secretspec get -f ~/dotfiles/secretspec.toml SSH_KEY_WAIST | ssh-add -
```

*(Note: When retrieving via `secretspec get` rather than `as_path` in `run`, SecretSpec outputs the secret value to stdout for `ssh-add -` to consume into memory.)*

### Bitwarden + SecretSpec vs. SOPS / Age

- **Bitwarden + SecretSpec**: Used for **operator/client credentials** (SSH private keys, personal tokens) unlocked interactively via `bw unlock`.
- **Out-of-Store Env / SOPS-Nix**: Headless boot-time secrets that must activate unattended without an interactive user session (such as `/root/wireless.env` on `waist`) live outside the Git store or belong in `sops-nix` encrypted with the host's `/etc/ssh/ssh_host_ed25519_key`.

---

## 4. Key Inventory, Restoration & mDNS Troubleshooting

### Authorized Public Keys ([`aspects/core/users.nix`](../aspects/core/users.nix))

Every NixOS host (`body`, `waist`, `wsl`) authorizes three Ed25519 public keys for user `mark`:
- `Body2Waist` (`bodyKey`)
- `Knee2Waist` (`kneeKey` — corresponds to `id_myWaist`)
- `Hand2Waist` (`handKey`)

### Local Restoration Scripts

- **Linux / NixOS-WSL** ([`scripts/restore_ssh_keys.sh`](../../scripts/restore_ssh_keys.sh)):
  - Under WSL, detects `/mnt/c/Users/mark/.ssh` and offers a direct copy into `~/.ssh/` (avoiding an extra `bw` login if Windows already restored keys).
  - Otherwise unlocks Bitwarden (`bw unlock --raw`), syncs the vault, downloads attachments (`id_aspire`, `id_gh_win`, `id_gitkraken`, `id_myHair`, `id_mySkull`, `id_myWaist`, `id_zafora`) from vault item `"SSH Keys"`, and enforces `0700` on `~/.ssh`, `0600` on private keys & `config`, and `0644` on `.pub` & `known_hosts`.
- **Windows** ([`windows/restore_ssh_keys.ps1`](../../windows/restore_ssh_keys.ps1) + [`windows/run_once_fix-ssh-permissions.ps1`](../../windows/run_once_fix-ssh-permissions.ps1)):
  - Pulls the same attachments into `%USERPROFILE%\.ssh` and locks down NTFS ACLs via `icacls` so Windows OpenSSH accepts the private keys.

### WSL2 `.local` mDNS Resolution Troubleshooting

`waist.local` is advertised via Avahi (`core-base`). If `ssh waist.local` fails to resolve from WSL2:
1. Verify [`windows/dot_wslconfig`](../../windows/dot_wslconfig) has been applied via `chezmoi apply` (`networkingMode=mirrored` enables LAN multicast/mDNS inside WSL2) and restart WSL from PowerShell (`wsl --shutdown`).
2. Confirm Avahi is running on Waist (`systemctl status avahi-daemon`).
3. As a temporary fallback, pass the LAN IP directly (`--target-host mark@192.168.1.X`).
