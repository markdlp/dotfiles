# NixOS Dendritic Architecture & Host Profiles

This document details the module system, multi-channel package strategy, binary caches, and host-specific hardware configurations under [`nix/`](../).

---

## 1. The Dendritic Pattern (`flake-parts` + `import-tree`)

Instead of maintaining nested manual `imports = [ ... ]` trees or host-coupled module paths, the flake uses the **Dendritic Pattern**:

1. **Auto-Discovery (`import-tree`)**: [`nix/flake.nix`](../flake.nix) passes `(import-tree ./aspects)` into `flake-parts.lib.mkFlake`. Every `.nix` file anywhere under [`nix/aspects/`](../aspects/) is automatically discovered and evaluated as a `flake-parts` module.
2. **Named NixOS Aspects**: Each file exports a self-contained NixOS module under `flake.modules.nixos.<aspect-name>` (enabled by `inputs.flake-parts.flakeModules.modules`).
3. **Composable Host Definitions**: Host configurations in [`nix/hosts/<hostname>/default.nix`](../hosts/) select the exact aspects they need via `config.flake.modules.nixos.<aspect-name>`.

```mermaid
flowchart LR
    F["nix/flake.nix
    flake-parts + import-tree"] --> A["nix/aspects/**.nix
    flake.modules.nixos.*"]
    A --> C["core-common
    base + users + zsh + tmux"]
    C --> B["body (x86_64-linux)
    nixos-26.05"]
    C --> W["waist (aarch64-linux)
    nixpkgs-unstable"]
    C --> L["wsl (x86_64-linux)
    nixpkgs-unstable"]
```

---

## 2. Multi-Channel & Binary Cache Strategy

### Channel Pinning vs. Selective Unstable Overlays

| Host | Base Channel | Rationale & Selective Unstable Packages |
| :--- | :--- | :--- |
| **`body`** | `nixpkgs` (`nixos-26.05`) | Stable desktop base (`GNOME`, `NVIDIA`, `KVM`). Selectively pulls fast-moving packages from `nixpkgs-unstable` (`pkgsUnstable`): `secretspec` (0.21+), `bitwarden-cli`, `zotero` (prebuilt Firefox ESR 140 runtime), `devenv`, `cachix`, and `antigravity-ide-fhs`. |
| **`waist`** | `nixpkgs-unstable` | Rolling packages and current Raspberry Pi 4 kernel/firmware support (`aarch64-linux`). |
| **`wsl`** | `nixpkgs-unstable` | Rolling CLI/dev toolchains synced with `nixos-wsl` (`inputs.nixos-wsl.inputs.nixpkgs.follows = "nixpkgs-unstable"`). |

### Configured Binary Substituters

| Cache URL | Defined In | Purpose |
| :--- | :--- | :--- |
| `https://cache.nixos.org` | NixOS default | Official NixOS & `nixpkgs-unstable` binary cache |
| `https://cache.numtide.com` | [`aspects/dev/antigravity.nix`](../aspects/dev/antigravity.nix) | Prebuilt `llm-agents.nix` packages (`antigravity-cli`, `antigravity-hub`) |
| `https://devenv.cachix.org` | [`aspects/dev/devenv.nix`](../aspects/dev/devenv.nix) | Prebuilt `devenv` and `cachix` binaries |

---

## 3. Aspect-to-Host Matrix

`core-common` ([`aspects/core/default.nix`](../aspects/core/default.nix)) bundles the four `core-*` modules and is imported by every host.

| Aspect Module | Source File | `body` | `waist` | `wsl` | Summary |
| :--- | :--- | :---: | :---: | :---: | :--- |
| `core-base` | [`aspects/core/base.nix`](../aspects/core/base.nix) | ✔ | ✔ | ✔ | Nix daemon, GC (`5d`), `Europe/Athens` + `el_GR` locale, Avahi mDNS, `nix-ld`, SSH config, Rust CLI suite, `secretspec` + `bw` |
| `core-users` | [`aspects/core/users.nix`](../aspects/core/users.nix) | ✔ | ✔ | ✔ | User `mark` (`wheel`, `networkmanager`), SSH `authorizedKeys`, global Git + LFS (`GIT_CONFIG_SYSTEM`) |
| `core-zsh` | [`aspects/core/zsh.nix`](../aspects/core/zsh.nix) | ✔ | ✔ | ✔ | Zsh + Oh-My-Zsh, Oh-My-Posh (`catppuccin_mocha`), hardened ZLE bindings, smart `kitten ssh`, `rebuild-*-bg` aliases, Nerd Fonts |
| `core-tmux` | [`aspects/core/tmux.nix`](../aspects/core/tmux.nix) | ✔ | ✔ | ✔ | Tmux (`Ctrl-Space`), Tokyo Night, `resurrect`/`continuum`, OSC 52 `yank`, `job-run`, `tmux-sessionizer`, `ssh-tmux` |
| `desktop-gnome` | [`aspects/desktop/gnome.nix`](../aspects/desktop/gnome.nix) | ✔ | — | — | GDM + GNOME, PipeWire (X11 bell teardown fix), CUPS, `dash-to-panel`, `Papirus-Dark`, click-to-mount media handling via `dconf` |
| `desktop-apps` | [`aspects/desktop/apps.nix`](../aspects/desktop/apps.nix) | ✔ | — | — | Workstation GUI apps, Firefox PWA, JetBrains `nix-ld` libraries, Flathub service (`nelson`, `scilab`), Zotero Better BibTeX hook |
| `desktop-kitty` | [`aspects/desktop/kitty.nix`](../aspects/desktop/kitty.nix) | ✔ | — | — | Kitty (`Ctrl+Shift`), Catppuccin Mocha, `kitty-scrollback-pager` (Neovim), `~/.config/kitty/ssh.conf` |
| `desktop-openspace` | [`aspects/desktop/openspace.nix`](../aspects/desktop/openspace.nix) | ✔ | — | — | Custom-wrapped OpenSpace astronomy visualization engine |
| `desktop-mbse` | [`aspects/desktop/mbse.nix`](../aspects/desktop/mbse.nix) | ✔ | — | — | Bubblewrap-sandboxed Eclipse Capella (`capella`, `capella-online`), `scram`, and `mbse-shell` |
| `hardware-nvidia` | [`aspects/hardware/nvidia.nix`](../aspects/hardware/nvidia.nix) | ✔ | — | — | Proprietary NVIDIA driver, modesetting, fine-grained power management, PRIME offload (`PCI:1:0:0` / `PCI:7:0:0`) |
| `hardware-storage` | [`aspects/hardware/storage.nix`](../aspects/hardware/storage.nix) | ✔ | — | — | Safe `ntfs-3g` (`udisks2` `mount_options.conf`) external drive defaults and pre-sleep (`sleep.target`) idle NTFS unmount hook |
| `hardware-rpi` | [`aspects/hardware/raspberry-pi.nix`](../aspects/hardware/raspberry-pi.nix) | — | ✔ | — | RPi 4 firmware, `vc4-kms-v3d`, `arm_boost`, `wpa_supplicant` (`/root/wireless.env`), hardened `sshd` |
| `virtualisation-docker` | [`aspects/virtualisation/docker.nix`](../aspects/virtualisation/docker.nix) | ✔ | ✔ | —* | Docker daemon with CDI enabled, `nftables`, auto-enables `nvidia-container-toolkit` when NVIDIA driver is active |
| `virtualisation-libvirt` | [`aspects/virtualisation/libvirt.nix`](../aspects/virtualisation/libvirt.nix) | ✔ | — | — | `NixVirt`, QEMU/KVM, `swtpm`, `virt-manager`, `dnsmasq` |
| `services-ntfy` | [`aspects/services/ntfy.nix`](../aspects/services/ntfy.nix) | — | ✔ | — | LAN `ntfy-sh` push notification server (`http://waist.local:2586`), open `read-write` topics, batched SQLite cache & 512 MB attachment cap |
| `services-futo-notes` | [`aspects/services/futo-notes.nix`](../aspects/services/futo-notes.nix) | — | ✔ | — | LAN `futo-notes-server` E2EE sync server (`http://waist.local:3005`), shared PostgreSQL 16 (`futo_notes`) + `/mnt/data/futo-notes/blobs`, `sops-nix` password |
| `services-marimo` | [`aspects/services/marimo.nix`](../aspects/services/marimo.nix) | — | ✔ | — | On-demand Marimo reactive notebook (`http://waist.local:2718`, `systemd-socket-proxyd` `30m` idle sleep), `sops-nix` token auth, OpenBLAS NumPy/SciPy + RTL-SDR (`pyrtlsdr`) |
| `dev-antigravity` | [`aspects/dev/antigravity.nix`](../aspects/dev/antigravity.nix) | ✔ | — | ✔ | `antigravity-cli` (`agy`), `antigravity-hub`, `antigravity-ide-fhs`, Numtide binary cache |
| `dev-c` | [`aspects/dev/c.nix`](../aspects/dev/c.nix) | ✔ | — | ✔ | `gnumake`, `clang-tools`, `universal-ctags`, `bear`, `gdb` |
| `dev-devenv` | [`aspects/dev/devenv.nix`](../aspects/dev/devenv.nix) | ✔ | — | ✔ | `devenv`, `cachix`, `direnv` + `nix-direnv`, Devenv Cachix binary cache |
| `dev-python` | [`aspects/dev/python.nix`](../aspects/dev/python.nix) | ✔ | — | ✔ | `uv`, Nix `marimo`, `nix-ld` scientific wheel libs, WSL `/mnt/<drive>` ext4 venv redirection, detached `tmux` `mrm` launcher |
| `dev-gnuradio` | [`aspects/dev/gnuradio.nix`](../aspects/dev/gnuradio.nix) | ✔ | — | ✔ | GNU Radio (`osmosdr`, `numpy`, `pyqt5`), `xterm` `x-terminal-emulator` shim, `.desktop` launcher |
| `dev-omnetpp` | [`aspects/dev/omnetpp.nix`](../aspects/dev/omnetpp.nix) | ✔ | — | ✔ | Declarative OMNeT++ 6.5.0 (Clang, Qt6 Qtenv + OSG 3D, OpenMPI, Eclipse IDE redirected to `~/.local/state/omnetpp`, `omnetpp-samples`) |
| `dev-java` | [`aspects/dev/java.nix`](../aspects/dev/java.nix) | — | — | ✔ | Eclipse Temurin JDK 25 (`programs.java`) |
| `wsl` | [`aspects/wsl/default.nix`](../aspects/wsl/default.nix) | — | — | ✔ | `NixOS-WSL`, WSLg Start Menu launchers, Docker Desktop integration + FHS `/bin` & `/usr/bin` shims, `aarch64` `binfmt`, Windows `.aws`/`.azure` symlinks |

*\*Note: On `wsl`, the Docker daemon runs via Windows Docker Desktop (`wsl.docker-desktop.enable = true`) paired with `pkgs.docker-client` rather than a separate Linux `dockerd` service.*

---

## 4. Host-Specific Engineering Details

### `body` — Dual-Boot Desktop Workstation ([`hosts/body/default.nix`](../hosts/body/default.nix))

- **Dual-Boot RTC Clock Sync**: `time.hardwareClockInLocalTime = true` (in `core-base`) keeps the motherboard RTC in local time (`Europe/Athens`), preventing 2-hour clock shifts when rebooting between Windows and NixOS.
- **Resilient DNS + Avahi mDNS Split**:
  - `services.resolved` provides local DNS caching and opportunistic DNS-over-TLS (`1.1.1.1#one.one.one.one`, `9.9.9.9#dns.quad9.net`) to prevent ISP router drops during parallel Nix fetches.
  - `MulticastDNS = false` is explicitly set in `resolved` so Avahi (`core-base`) owns `.local` discovery without port `5353` conflicts. Avahi ignores virtual bridges (`virbr*`, `docker*`).
- **Fast Boot, Limine Bootloader & Off-Device ARM Builds**: `NetworkManager-wait-online.enable = false`, `hardware.bluetooth.powerOnBoot = false`, **Limine** (`boot.loader.limine`, Catppuccin Mocha palette, capped at 5 generations) chainloading Windows 11 directly from the Windows NVMe's 200 MB ESP (`guid(5b5523c3-88b1-4f64-af6c-6f7f5e2c1752)`) so Windows never locks `body`'s NVMe (`IsSystem = True`) against `wsl --mount`, and `boot.binfmt.emulatedSystems = [ "aarch64-linux" ]` for compiling `waist` closures locally.
- **Safe Dual-Boot NTFS Storage (`hardware-storage`)**: Prioritizes `ntfs-3g` (`ntfs_drivers=ntfs,ntfs3`) in `/etc/udisks2/mount_options.conf` with user ownership (`uid=$UID,gid=$GID`), `dmask=0022,fmask=0133`, `windows_names`, `hide_hid_files`, and `hide_dot_files` — strictly without `force` or `remove_hiberfile`. Paired with GNOME click-to-mount (`automount = false`) and `ntfs-pre-sleep-unmount.service`, which syncs and cleanly unmounts idle `/run/media/*` NTFS mounts before `sleep.target` (`mem_sleep_default=deep`).

### `waist` — Headless Raspberry Pi 4 ([`hosts/waist/default.nix`](../hosts/waist/default.nix))

- **Out-of-Store Wi-Fi Credentials**: [`aspects/hardware/raspberry-pi.nix`](../aspects/hardware/raspberry-pi.nix) configures `networking.wireless` on `wlan0` with `secretsFile = "/root/wireless.env"` and `pskRaw = "ext:WIFI_PSK"`. The PSK remains root-readable (`0600`) on the Pi and never enters world-readable `/nix/store` derivations.
- **Cross-Build Check Bypass**: `system.checks = lib.mkForce [ ]` disables build-time local execution checks that otherwise fail with architecture mismatch errors when building `aarch64-linux` derivations via QEMU `binfmt` on `x86_64-linux` hosts.
- **Hardened OpenSSH Server**: Root SSH login and password authentication are disabled; access is strictly via the Ed25519 keys in `core-users`.
- **LAN Push Notification Server (`ntfy-sh`)**: [`aspects/services/ntfy.nix`](../aspects/services/ntfy.nix) runs `services.ntfy-sh` directly on `:2586` (`http://waist.local:2586`, TCP `2586` opened in firewall) so it coexists cleanly with Docker container ports while batching SQLite cache writes (`48h` retention) and capping attachments (`512M`) to protect the SD card.
- **On-Demand Marimo Notebook & RTL-SDR (`services-marimo`)**: [`aspects/services/marimo.nix`](../aspects/services/marimo.nix) exposes a curated Nix Python environment (Marimo, OpenBLAS-backed NumPy/SciPy, `pyrtlsdr`, Matplotlib/Altair, Pandas, `httpx`, `psycopg`, `sqlglot`) behind `systemd-socket-proxyd` on `:2718` (`http://waist.local:2718` → `127.0.0.1:12718`) with a `30m` idle sleep (`StopWhenUnneeded = true`, 0 MB idle RAM) and `512M`/`768M` memory caps. Notebooks persist on `/mnt/data/marimo/notebooks` (`2770 marimo:marimo`, with `mark` in `marimo` and `plugdev`), auth uses `--token-password-file` from `sops-nix` (`marimo_token_password`), and `hardware.rtl-sdr.enable = true` plus `DeviceAllow = [ "char-usb_device rwm" ]` grants confined RTL2832U USB access.

### `wsl` — NixOS on WSL2 ([`hosts/wsl/default.nix`](../hosts/wsl/default.nix) & [`aspects/wsl/default.nix`](../aspects/wsl/default.nix))

- **Docker Desktop FHS Compatibility**: Docker Desktop probes WSL distributions via `wsl.exe -e test` and `wsl.exe -e whoami` without invoking a login shell, expecting standard `/bin` and `/usr/bin` paths. Both `system.activationScripts.fhsBin` and `systemd.tmpfiles.rules` maintain symlinks for `coreutils`, `bash`, and `nixos-rebuild` in `/bin` and `/usr/bin`.
- **Unprotected `binfmt` for QEMU**: `wsl.wslConf.boot.protectBinfmt = false` allows `systemd-binfmt` to register the `aarch64-linux` QEMU user-mode emulator inside WSL2.
- **FHS Sandbox Git Inheritance**: [`aspects/core/users.nix`](../aspects/core/users.nix) sets `GIT_CONFIG_SYSTEM = "/etc/static/gitconfig"` so FHS bubblewrap environments (such as `antigravity-ide-fhs`, which replaces `/etc`) still inherit the system Git identity and Git LFS configuration.
- **Linux-Native Python & Marimo (`dev-python` + `dev-devenv`)**: All Windows Python/`uv`/Marimo work is offloaded into NixOS-WSL (`dev-python` + `dev-devenv`), with `programs.nix-ld.libraries` for manylinux wheels, automatic `UV_PROJECT_ENVIRONMENT` redirection off `/mnt/<drive>` (OneDrive) onto native ext4 (`~/.cache/uv/wsl-venvs/`), and a detached `tmux` `mrm` launcher that mirrors `127.0.0.1:2718` to the Windows Edge PWA via `networkingMode=mirrored` and `wsl.interop`.
- **WSLg Start Menu Integration**: `wsl.startMenuLaunchers = true` automatically surfaces graphical NixOS `.desktop` applications (such as `OMNeT++ IDE` and `GNU Radio Companion`) in the Windows Start Menu via WSLg.
