# System Housekeeping, Service Inspection & Dual-Boot Sync

This guide documents the Zsh and PowerShell maintenance scripts in [`scripts/`](../../scripts/) and [`windows/`](../../windows/), the dual-boot Minecraft sync workflow, and the operational inspection playbook for native NixOS services on **`waist`** that replaced Docker.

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

---

## 3. Waist Native Services Inspection Playbook

[`hosts/waist/default.nix`](../hosts/waist/default.nix) replaced `virtualisation-docker` with declarative NixOS `systemd` services under [`aspects/services/`](../aspects/services/). All persistent application state lives on the external USB ext4 drive `/mnt/data` (label `WAIST_DATA`, defined in [`hosts/waist/hardware-configuration.nix`](../hosts/waist/hardware-configuration.nix)), while [`aspects/hardware/raspberry-pi.nix`](../aspects/hardware/raspberry-pi.nix) protects the Pi 4's 4 GB RAM and SD card with `zramSwap` (`50%`, `zstd`) and a `100M` `journald` cap.

*(Other always-native `waist` services are documented separately: `ntfy-sh` `:2586` and `marimo` / `marimo-proxy` `:2718` in [`architecture.md`](./architecture.md), and `mail-queue-dispatch` in [`terminal-stack.md`](./terminal-stack.md#6-terminal-email-aerc--scheduled-delivery-mail-later).)*

### 3.1 Migrated Service Inventory

| Service & Aspect | Systemd Unit(s) | Endpoint / Port | Activation | Data & DB (`/mnt/data`) | Memory (`High` / `Max`) |
| :--- | :--- | :--- | :--- | :--- | :---: |
| **PostgreSQL 16** ([`postgresql.nix`](../aspects/services/postgresql.nix)) | `postgresql.service` | Local Unix socket | Always-on | `/mnt/data/postgresql/16` (shared DB) | `256M` / `384M` |
| **Linkwarden** ([`linkwarden.nix`](../aspects/services/linkwarden.nix)) | `linkwarden.service`, `linkwarden-worker.service` | `http://waist.local:3000` | Always-on | `/mnt/data/linkwarden/{data,cache}` + PostgreSQL (`linkwarden`) | Web `512M`/`768M`, Worker `640M`/`1024M` |
| **Mealie** ([`mealie.nix`](../aspects/services/mealie.nix)) | `mealie.service` | `http://waist.local:9925` | Always-on | `/mnt/data/mealie` (SQLite) | `300M` / `512M` |
| **Actual Budget** ([`actual.nix`](../aspects/services/actual.nix)) | `actual.service` | `https://waist.local:5006` *(TLS)* | Always-on | `/mnt/data/actual/{server-files,user-files}` + `selfhost.{crt,key}` | `192M` / `384M` |
| **OpenBooks** ([`openbooks.nix`](../aspects/services/openbooks.nix)) | `openbooks.service` | `http://waist.local:8090` | Always-on | `/mnt/data/openbooks` (`books/`) | `128M` / `256M` |
| **FUTO Notes** ([`futo-notes.nix`](../aspects/services/futo-notes.nix)) | `futo-notes.service` | `http://waist.local:3005` | Always-on | `/mnt/data/futo-notes/blobs` + PostgreSQL (`futo_notes`) | `128M` / `256M` |
| **Stirling-PDF** ([`stirling-pdf.nix`](../aspects/services/stirling-pdf.nix)) | `stirling-pdf-proxy.socket`, `stirling-pdf-proxy.service`, `stirling-pdf.service` | `http://waist.local:8080` → `127.0.0.1:18080` | **On-demand** (`15m` idle sleep) | `/mnt/data/stirling-pdf/{configs,pipeline,tessdata}` | `640M` / `900M` (`-Xmx512m`) |

### 3.2 Docker → Systemd Quick Reference

| Old Docker Command | Native NixOS / Systemd Equivalent on `waist` |
| :--- | :--- |
| `docker ps -a` | `systemctl list-units --all postgresql.service linkwarden.service linkwarden-worker.service mealie.service actual.service openbooks.service futo-notes.service 'stirling-pdf*'` |
| `docker logs -f --tail 100 <svc>` | `journalctl -u <unit> -n 100 -f` |
| `docker stats` | `systemd-cgtop --order=memory` *(or `btop`)* |
| `docker inspect <svc>` | `systemctl cat <unit>` *(effective unit)* / `systemctl show <unit> -p ActiveState,SubState,Result,MemoryCurrent,MemoryHigh,MemoryMax` |
| `docker compose restart <svc>` | `sudo systemctl restart <unit>` |
| `docker exec -it postgres psql ...` | `sudo -u postgres psql` |
| `docker volume inspect / ls` | `findmnt /mnt/data && sudo ls -la /mnt/data/<service>` |

### 3.3 One-Shot Health Triage

Connect to `waist` (`ssh waist.local` or `ssh-tmux waist.local`), or wrap any command in `ssh waist.local '...'`:

```zsh
# 1. Check for any failed system units across the host
systemctl --failed

# 2. Check status of all migrated services (and the Stirling-PDF socket listener)
systemctl list-units --all \
  postgresql.service \
  linkwarden.service linkwarden-worker.service \
  mealie.service actual.service openbooks.service futo-notes.service \
  stirling-pdf-proxy.socket stirling-pdf-proxy.service stirling-pdf.service

# 3. Verify listening TCP sockets (expect 3000, 3005, 5006, 8080 [systemd], 8090, 9925)
sudo ss -tlnp

# 4. Check RAM, zram swap, per-service cgroup memory usage, and kernel OOM kills
free -h && zramctl
systemd-cgtop --order=memory -n 1
journalctl -k -g "oom|Out of memory" --no-pager

# 5. Confirm /mnt/data (WAIST_DATA USB drive) is mounted, has free space, and intact ownership
findmnt /mnt/data
duf --only local
sudo ls -ld /mnt/data/{postgresql,linkwarden,mealie,actual,openbooks,futo-notes,stirling-pdf}
sudo dust -d 2 /mnt/data
```

> [!NOTE]
> - On-demand socket-proxied backends are **supposed** to be `inactive (dead)` (or absent from `list-units` before first wake) when idle: `stirling-pdf.service` / `stirling-pdf-proxy.service` stop after 15 minutes idle (`stirling-pdf-proxy.socket` `:8080`), and `marimo.service` / `marimo-proxy.service` stop after 30 minutes idle (`marimo-proxy.socket` `:2718`, once deployed). Verify their `.socket` units are `active (listening)`. Timer-driven `Type=oneshot` units (such as `mail-queue-dispatch.service` behind `mail-queue-dispatch.timer`) are likewise expected to be `inactive (dead)` between runs.
> - `systemctl --failed` alone does **not** catch always-on daemons that systemd stopped cleanly (`SIGTERM` → `inactive (dead)`, `Result=success`), such as after a transient `/mnt/data` USB disconnect on `RequiresMountsFor=/mnt/data`. Use the boot-enabled daemon audit in Section 3.4 below.

### 3.4 Auditing & Reactivating Stopped Services (Without Rebuilding)

Use in-place `systemctl start` rather than `nixos-rebuild switch` when bringing stopped services back online:
- **Idempotent on active services**: `systemctl start` is a no-op for units that are already running (unlike `restart`), so active daemons keep their PID and state.
- **Preserves out-of-tree services**: Leaves `/nix/var/nix/profiles/system` untouched, keeping services deployed from another host (such as `40c3` / `ticket-monitor.service` built from `body`) running without needing to boot or mount `body`.
- **Keeps on-demand backends asleep**: Socket-activated backends (`stirling-pdf.service`, `marimo.service`, both with `wantedBy = [ ]`) stay at `0 MB` idle RAM while their `.socket` listeners and `.timer` units are ensured active.

*(If you actually need to run `nixos-rebuild switch` for `waist` from Windows/WSL while preserving out-of-tree modules stored on `body`, see [`deployments-and-secrets.md`](./deployments-and-secrets.md#rebuilding-waist-from-windowswsl-with-out-of-tree-modules-on-body).)*

#### 1. Audit Stopped Boot-Enabled Daemons

This checks every service enabled in `/etc/systemd/system/*.target.wants/` while skipping `Type=oneshot` units. It covers both dotfiles-managed services and out-of-tree units (like `ticket-monitor.service`) without falsely flagging on-demand (`wantedBy = [ ]`) backends.

- **From Zsh (`wsl`, `body`, or directly on `waist`)**:
  ```zsh
  ssh waist.local 'for u in /etc/systemd/system/*.target.wants/*.service(N); do unit="${u:t}"; [ "$(systemctl show -p Type --value "$unit")" = "oneshot" ] && continue; state="$(systemctl is-active "$unit")"; [ "$state" = "active" ] || echo "INACTIVE: $unit ($state)"; done'
  ```
- **From Windows PowerShell** *(keep single quotes `'...'` so PowerShell does not expand `$` locally)*:
  ```powershell
  ssh myWaist 'for u in /etc/systemd/system/*.target.wants/*.service(N); do unit="${u:t}"; [ "$(systemctl show -p Type --value "$unit")" = "oneshot" ] && continue; state="$(systemctl is-active "$unit")"; [ "$state" = "active" ] || echo "INACTIVE: $unit ($state)"; done'
  ```

#### 2. Reactivate All Stopped Services In-Place

First confirm `/mnt/data` is mounted (`ssh myWaist 'findmnt /mnt/data'`), then converge the system targets (`sudo systemctl start multi-user.target sockets.target timers.target` starts any stopped `Wants=` services, sockets, and timers without restarting already-active units):

- **From Zsh (`wsl` / `body`)**:
  ```zsh
  ssh waist.local 'sudo systemctl start multi-user.target sockets.target timers.target'
  ```
- **From Windows PowerShell**:
  ```powershell
  ssh myWaist 'sudo systemctl start multi-user.target sockets.target timers.target'
  ```
- **Fallback (explicit per-unit sweep for stopped boot-enabled daemons)**:
  ```powershell
  ssh myWaist 'for u in /etc/systemd/system/*.target.wants/*.service(N); do unit="${u:t}"; [ "$(systemctl show -p Type --value "$unit")" = "oneshot" ] && continue; [ "$(systemctl is-active "$unit")" = "active" ] || sudo systemctl start "$unit"; done; sudo systemctl start sockets.target timers.target'
  ```
- **Targeted start** (when you only want specific units):
  ```zsh
  sudo systemctl start actual.service linkwarden-worker.service mealie.service openbooks.service
  ```

*(If SSH keys are not on disk, wrap the Zsh command with `BW_SESSION=$(bw unlock --raw) secretspec run -f ~/dotfiles/secretspec.toml -S waist -- ...`.)*

#### 3. Passive Post-Start Verification

Avoid probing `:8080` or `:2718` during routine checks so `stirling-pdf.service` and `marimo.service` stay asleep:

```powershell
ssh myWaist 'systemctl --failed --no-pager; curl -sSI --max-time 5 http://127.0.0.1:3000 | head -n 1; curl -sf --max-time 5 http://127.0.0.1:3005/health; echo; curl -ksSI --max-time 5 https://127.0.0.1:5006 | head -n 1; curl -sf --max-time 5 http://127.0.0.1:9925/api/app/about | head -c 160; echo; curl -sSI --max-time 5 http://127.0.0.1:8090 | head -n 1; curl -sf --max-time 5 http://127.0.0.1:2586/v1/health; echo; systemctl is-active stirling-pdf-proxy.socket stirling-pdf.service mail-queue-dispatch.timer'
```

*(Note: Use bare `echo` rather than `echo ""` or `printf "\n"` inside Windows OpenSSH single-quoted commands, as `ssh.exe` strips inner double quotes and backslashes. Mealie can take 5–15 s after `start` to finish warming up on the Pi 4.)*

### 3.5 Per-Service Inspection & Live Probes

#### Linkwarden (`linkwarden` + `linkwarden-worker`)
Custom `aarch64` build in [`packages/linkwarden.nix`](../packages/linkwarden.nix) (uses cached `pkgs.chromium` for archiving, runs `prisma migrate deploy` on web startup, `MAX_WORKERS=1`), backed by local PostgreSQL and `sops-nix` (`linkwarden_nextauth_secret` in [`hosts/waist/secrets.yaml`](../hosts/waist/secrets.yaml)):

```zsh
# Stream web server (migrations + Next.js) and background archiver logs together
journalctl -u linkwarden -u linkwarden-worker -n 100 -f

# Probe HTTP response
curl -sSI http://127.0.0.1:3000 | head -n 5

# Verify SOPS secret exists with correct ownership (0400 linkwarden:linkwarden) without printing it
sudo ls -la /run/secrets/linkwarden_nextauth_secret

# Check archive storage & cache growth on /mnt/data
sudo dust -d 2 /mnt/data/linkwarden
```

#### PostgreSQL 16 (`postgresql`)
Shared database cluster at `/mnt/data/postgresql/16` (`max_connections = 40`, `shared_buffers = 128MB`):

```zsh
# Service status & recent database logs
systemctl status postgresql --no-pager
journalctl -u postgresql -n 50 --no-pager

# List databases, sizes, and active client connections
sudo -u postgres psql -c "\l+"
sudo -u postgres psql -c "SELECT datname, numbackends, xact_commit, xact_rollback FROM pg_stat_database WHERE datname NOT LIKE 'template%';"

# Inspect Linkwarden schema / row counts
sudo -u postgres psql -d linkwarden -c "\dt"
```

#### Stirling-PDF (`stirling-pdf-proxy.socket` → `stirling-pdf.service`)
Runs on demand behind `systemd-socket-proxyd` (`:8080` → `127.0.0.1:18080`), with `ExecStartPost` polling `/api/v1/info/status` up to 120 s (`TimeoutStartSec = 150s`) and `/mnt/data/stirling-pdf/tessdata` bind-mounted read-only to `/usr/share/tessdata`:

```zsh
# Passive check (does NOT wake the JVM)
systemctl status stirling-pdf-proxy.socket stirling-pdf-proxy.service stirling-pdf.service --no-pager

# Active wake & health probe (cold start takes ~15-60s on RPi 4)
curl -sf http://127.0.0.1:8080/api/v1/info/status

# Stream socket proxy and JVM backend logs while waking/processing
journalctl -u stirling-pdf-proxy -u stirling-pdf -n 100 -f

# Check installed OCR language packs
ls -la /mnt/data/stirling-pdf/tessdata
```

#### Actual Budget (`actual`)
Listens over **HTTPS** on `[::]:5006` using `/mnt/data/actual/selfhost.{crt,key}` (`20 MB` upload cap):

```zsh
# Status, logs, and HTTPS probe (-k required for self-signed LAN certificate)
systemctl status actual --no-pager
journalctl -u actual -n 50 --no-pager
curl -ksSI https://127.0.0.1:5006 | head -n 5

# Check certificate/key ownership and expiration date
sudo ls -la /mnt/data/actual/selfhost.*
curl -ksvI https://127.0.0.1:5006 2>&1 | rg 'subject:|expire date:|SSL connection'
```

#### Mealie (`mealie`) & OpenBooks (`openbooks`)
Mealie uses SQLite inside `/mnt/data/mealie` (`database.createLocally = false`); OpenBooks persists downloaded ebooks under `/mnt/data/openbooks/books`:

```zsh
# Mealie: status, logs, and API version/health check
systemctl status mealie --no-pager
journalctl -u mealie -n 50 --no-pager
curl -sf http://127.0.0.1:9925/api/app/about

# OpenBooks: status, logs, HTTP check, and persisted downloads
systemctl status openbooks --no-pager
journalctl -u openbooks -n 50 --no-pager
curl -sSI http://127.0.0.1:8090 | head -n 5
sudo ls -la /mnt/data/openbooks/books
```

#### FUTO Notes (`futo-notes`)
Static Go release binary (`v0.8.1`, `arm64`) in [`pkgs/futo-notes-server/package.nix`](../pkgs/futo-notes-server/package.nix), backed by the shared PostgreSQL 16 cluster (`futo_notes` DB via Unix socket peer auth, `DB_POOL_MAX=5`), encrypted blobs at `/mnt/data/futo-notes/blobs`, and `sops-nix` (`futo_notes_password` in [`hosts/waist/secrets.yaml`](../hosts/waist/secrets.yaml) rendered into `/run/secrets/rendered/futo-notes.env`):

```zsh
# Status, logs, and health probe
systemctl status futo-notes --no-pager
journalctl -u futo-notes -n 50 --no-pager
curl -sf http://127.0.0.1:3005/health

# Verify rendered SOPS env file exists with correct ownership (0400 futo_notes:futo_notes) without printing it
sudo ls -la /run/secrets/rendered/futo-notes.env

# Inspect PostgreSQL tables and encrypted blob storage on /mnt/data
sudo -u postgres psql -d futo_notes -c "\dt"
sudo dust -d 2 /mnt/data/futo-notes/blobs
```

> [!NOTE]
> Before deploying `services-futo-notes` for the first time, add `futo_notes_password` to `nix/hosts/waist/secrets.yaml` using `sops nix/hosts/waist/secrets.yaml` from `body` or `waist` (the hosts holding the matching age keys in [`.sops.yaml`](../../.sops.yaml)).

### 3.6 Common Failure Modes & Recovery

| Symptom | Likely Cause | Diagnostic / Recovery |
| :--- | :--- | :--- |
| Multiple services report `dependency` / refused start | External USB drive `WAIST_DATA` failed to mount at `/mnt/data` (`RequiresMountsFor=/mnt/data`) | Run `findmnt /mnt/data` and `lsblk -f`; remount with `sudo mount /mnt/data`, then restart affected units. |
| Always-on services are `inactive (dead)` with `Result=success` (`systemctl --failed` shows `0` units) | Transient USB disconnect/re-enumeration (e.g. `WAIST_DATA` dropped `/dev/sda1` and reappeared as `/dev/sdb1`) triggered `RequiresMountsFor=/mnt/data` to cleanly stop dependents with `SIGTERM`; remounting does not auto-start them | Confirm with `journalctl -k -g "usb|EXT4-fs" --no-pager` and `findmnt /mnt/data`, then reactivate all stopped units in-place via Section 3.4 (`sudo systemctl start multi-user.target sockets.target timers.target`). |
| Service restarts with `Result=oom-kill` (`status=9/KILL`) | Hit cgroup `MemoryMax` (most common on `linkwarden-worker` Chromium spikes or `stirling-pdf` large OCR jobs) | Confirm via `systemctl show <unit> -p Result,OOMPolicy,MemoryPeak` and `journalctl -k -g oom`. Check `zramctl` and raise `MemoryHigh`/`MemoryMax` in the service aspect if recurring. |
| `stirling-pdf` times out on first request | Cold JVM boot exceeded client timeout or `TimeoutStartSec=150s` under CPU/RAM contention | Watch `journalctl -u stirling-pdf -f`; retry once `/api/v1/info/status` returns `UP`. |
| `actual.service` exits immediately on start | Missing or unreadable `/mnt/data/actual/selfhost.{key,crt}` for user `actual` | Check `journalctl -u actual -n 30` and ensure `actual:actual` can read both files (`0640` / `0600`). |
| `linkwarden.service` fails startup or login | Missing `/run/secrets/linkwarden_nextauth_secret`, PostgreSQL not ready, or failed Prisma migration | Check `journalctl -u linkwarden -n 80`, verify `postgresql.service` is `active`, and check `/run/secrets/linkwarden_nextauth_secret` permissions. |
| Unsure what a config edit will restart before deploying | Pending NixOS change to a service aspect | From `wsl`/`body`, run `nixos-rebuild dry-activate --flake ~/dotfiles/nix\#waist --target-host waist.local --sudo` first. |
