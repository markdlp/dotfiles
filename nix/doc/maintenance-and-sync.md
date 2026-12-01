# System Housekeeping, Launcher Hygiene & Dual-Boot Sync

This guide documents the Zsh and PowerShell maintenance scripts in [`scripts/`](../../scripts/) and [`windows/`](../../windows/), including their safety guarantees, backup locations, and conflict-resolution rules.

---

## 1. NixOS & GNOME Housekeeping Suite ([`scripts/`](../../scripts/))

Shared library [`scripts/lib/housekeep_common.zsh`](../../scripts/lib/housekeep_common.zsh) powers three scripts designed to keep NixOS hosts (especially `body` with GNOME, Flatpak, JetBrains Toolbox, and Firefox PWAs) free of stale state.

### `scripts/housekeep_system.zsh` — Full System Maintenance

```zsh
./scripts/housekeep_system.zsh [-n|--dry-run] [--older-than <age>] [--skip-launcher]
```

Steps executed interactively (nothing mutates state without confirmation; `-n` previews everything):
1. **Disk Usage**: Displays local filesystem usage via `duf --only local` (or `df -h`).
2. **Systemd Health**: Reports any failed system (`systemctl --failed`) or user (`systemctl --user --failed`) units.
3. **Nix Generations & Garbage Collection**: Lists the last 10 `/nix/var/nix/profiles/system` generations and offers user + root `nix-collect-garbage --delete-older-than <age>` (default `5d`, matching `core-base`).
4. **Store Deduplication**: Offers `nix store optimise` to hardlink identical files in `/nix/store`.
5. **Journal Vacuuming**: Prints `journalctl --disk-usage` and offers `sudo journalctl --vacuum-time=14d`.
6. **Backup Snapshot Pruning**: Checks `~/.local/state/housekeep-backups` size and offers cleanup.
7. **Launcher Hygiene Chain**: On graphical hosts (unless `--skip-launcher` is passed), offers to run `audit_launcher.zsh` followed by `clean_launcher.zsh`.

---

### `scripts/audit_launcher.zsh` — Read-Only Launcher & Profile Audit

```zsh
./scripts/audit_launcher.zsh [-a|--all]
```

Purely read-only inspection across XDG application dirs, autostart entries, MIME mappings, imperative packages, and GNOME `dconf`:

| Classification | Meaning |
| :--- | :--- |
| `BROKEN_SYMLINK` | Dangling `.desktop` symlink in `~/.local/share/applications` or `~/.config/autostart` (common after old Nix store paths are GC'd). |
| `BROKEN` / `NO_EXEC` | `Exec=` binary no longer exists on `$PATH` or at its absolute path. |
| `TRYEXEC_MISSING` | `TryExec=` binary is missing. |
| `BROKEN_FLATPAK` | `Exec=flatpak run <app-id>` targets a Flatpak application that is no longer installed. |
| `SHADOWS` | A user-local `.desktop` file overrides a valid system/Nix/Flatpak launcher with the same desktop ID. |
| `INTENTIONAL_HIDE` | User override with `Hidden=true` or `NoDisplay=true` intentionally hiding a system launcher (preserved during cleanup). |

Also checks:
- Dangling `.desktop` IDs inside `~/.config/mimeapps.list` and `~/.local/share/applications/mimeapps.list`.
- Imperative packages lingering in `nix profile list` or `nix-env -q` (which can shadow declarative `environment.systemPackages`).
- Undeclared system/user Flatpaks (anything outside `HK_DECLARED_SYSTEM_FLATPAKS`: `io.github.nelson_lang.Nelson` and `org.scilab.Scilab`).
- Dead entries pinned in GNOME `/org/gnome/shell/favorite-apps`.

---

### `scripts/clean_launcher.zsh` — Interactive Backed-Up Cleanup

```zsh
./scripts/clean_launcher.zsh [-n|--dry-run] [--purge]
```

- **Safe Backup-by-Default**: Unless `--purge` is passed, removed `.desktop` files and stale `mimeinfo.cache` files are **moved** into `~/.local/state/housekeep-backups/<YYYYMMDD_HHMMSS>/` rather than deleted.
- Prompts interactively (`[y]es / [n]o / [a]ll broken / [q]uit`) across broken launchers, shadowing launchers, imperative `nix-env` / `nix profile` entries, undeclared Flatpaks + `flatpak uninstall --unused`, and dead `/org/gnome/shell/favorite-apps` pins, then refreshes `update-desktop-database` and `gtk-update-icon-cache`.

---

## 2. Dual-Boot Minecraft Instance Sync

Bidirectionally synchronizes a Minecraft instance between **Windows (ATLauncher)** and **NixOS (PrismLauncher)** across dual-boot (`body`) or WSL (`\\wsl.localhost\nixos\...`).

### Invoking the Sync

- **From NixOS (`body` — requires Windows NTFS partition mounted, e.g. under `/run/media/mark/...`)**:
  ```zsh
  # Preview sync actions first
  ./scripts/sync_mc_instance.zsh --dry-run

  # Run bidirectional sync (auto-discovers most recently played instance)
  ./scripts/sync_mc_instance.zsh

  # Target a specific instance name explicitly
  ./scripts/sync_mc_instance.zsh --instance "MyModpack"
  ```

- **From Windows PowerShell (placed at `~\Sync-McInstance.ps1` by `chezmoi apply`)**:
  ```powershell
  # Preview sync actions first (-DryRun or -WhatIf)
  pwsh -File "$HOME\Sync-McInstance.ps1" -DryRun

  # Run bidirectional sync against \\wsl.localhost\nixos\... (or pass -NixInstance)
  pwsh -File "$HOME\Sync-McInstance.ps1"

  # Target a specific instance explicitly
  pwsh -File "$HOME\Sync-McInstance.ps1" -InstanceName "MyModpack"
  ```

### Hybrid Merge Rules & Conflict Safety

Both scripts implement identical timestamp-based reconciliation (`2s` FAT/NTFS mtime tolerance by default):

| Subdirectory / File | Sync Strategy | Rationale |
| :--- | :--- | :--- |
| **`saves/<world>/`** | **Per-world newest-wins mirror** (`--delete` / `/MIR`, excluding `session.lock` & `*.tmp`) | Compares each world's `level.dat` mtime independently so playing World A on Windows and World B on NixOS preserves progress in both worlds without corrupting region files. |
| **`mods/` + `config/`** | **Coupled unit newest-wins mirror** | Evaluates max mtime across `mods/` and `config/` (including directory mtimes so mod removals are detected) as a single atomic unit so mod jars and config files never drift out of sync. |
| **`resourcepacks/`, `shaderpacks/`** | **Additive newest-wins merge** (no deletions) | Packs added on either OS propagate to both sides; updated packs overwrite older copies. |
| **`options.txt`, `servers.dat`** | **Per-file newest-wins** | Keeps server lists and keybinds/settings aligned with whichever side was played last. |

### Safety Backups & Read-Only Fallback

- **Pre-Overwrite Snapshots**: Before any world, `mods/`, `config/`, or settings file is overwritten or deleted, the displaced files are backed up into:
  - NixOS: `~/.local/share/minecraft-sync-backups/<instance>-<YYYYMMDD-HHMMSS>/`
  - Windows: `%LOCALAPPDATA%\MinecraftSyncBackups\<instance>-<YYYYMMDD-HHMMSS>\`
  - Automatically retains the **5 most recent** backup runs (`MAX_BACKUPS` / `-KeepBackups`).
- **Read-Only Mount Fallback**: If the opposite OS filesystem is mounted read-only (e.g., Windows Fast Startup left NTFS hibernated), the script warns and automatically degrades to safe **pull-only mode** into the local writable launcher without failing.

### Environment & Parameter Overrides

| Setting | NixOS Env Var (`sync_mc_instance.zsh`) | PowerShell Parameter (`Sync-McInstance.ps1`) | Default |
| :--- | :--- | :--- | :--- |
| ATLauncher Root | `ATLAUNCHER_ROOT` | `-ATLauncherRoot` | `/run/media/mark/.../ATLauncher` / `$env:APPDATA\ATLauncher` |
| PrismLauncher Root | `PRISM_ROOT` | `-PrismRoot` | `~/.local/share/PrismLauncher` / `\\wsl.localhost\nixos\...` |
| Explicit Paths | `WIN_INSTANCE` / `NIX_INSTANCE` | `-WinInstance` / `-NixInstance` | Auto-discovered by newest `level.dat` |
| Backup Retention | `MAX_BACKUPS` | `-KeepBackups` | `5` |
| Timestamp Tolerance | `TOLERANCE` | `-ToleranceSeconds` | `2` (seconds) |
